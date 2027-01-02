################################################################################
# GCAM-ROK: CO2 variables by inventory category (Korea only)
#
# Recomputes the "Emissions|CO2|..." variables of one region from the queries of
# the project, so that each variable holds one category of the national
# inventory (kaist/rok/README.md). Follows gcamreport::get_co2_emiss() (CO2 by
# technology, sector totals brought to the no-bio query, map to variables, CO2
# of resource production) with rules of its own:
#   1. map     the package's map, then data/rok_co2_map.csv (* = every subsector
#              or technology of the sector);
#   2. no-bio  a sector's bio difference stays with its technologies that are not
#              coal, gas or oil;
#   3. carrier process carbon inputs of a technology (data/rok_carbon_carriers.csv)
#              go to their own variables;
#   4. owner   pooled autoproducer plants by owner and fuel
#              (data/kor_plant_owners_by_code.csv, data/owner_variables.csv);
#   5. share   a part of a sector's CO2, by fuel and year, belongs to another category
#              (data/kor_other_industry_minerals.csv: other industry's glass, ceramics,
#              lime and other non-cement minerals, 1.A.2.f); the rest stays with the row;
#   6. years   a map row may name a first year and the variable before it;
#   7. users   the producers of the waste fuel carry its carbon in the model (plastic sent to energy recovery and the
#              market's own supply of other fossil waste, a resource). Their CO2 goes to the technologies that burn
#              the fuel, in proportion to each one's waste fuel times the inventory's carbon factor of its sector
#              (data/kor_waste_fuel_factors.csv); a user's part then follows that technology's own rule (map, owner
#              or share), so the plants' part goes on to their owners (fuel "waste" of the owner table).
# All functions are data in, data out. Query tables have the rgcam columns
# (scenario, region, sector, subsector, technology, year, value; MtC).
################################################################################

rok_strip_decile <- function(x) sub("_d[0-9]+$", "", x)

# Variables a row counts in: the leaf, its parents, and the total of energy and
# industrial processes when the leaf is under one of the two.
rok_var_chain <- function(leaf) {
  p <- strsplit(leaf, "|", fixed = TRUE)[[1]]
  out <- vapply(seq(2, length(p)), function(i) paste(p[seq_len(i)], collapse = "|"), character(1))
  if (length(p) > 2 && p[3] %in% c("Energy", "Industrial Processes")) {
    out <- c(out, paste(p[1], p[2], "Energy and Industrial Processes", sep = "|"))
  }
  # the template's totals of buildings and of buildings with agriculture, forestry and fishing are not parents by name
  # (the package's map lists them for every building and farm technology)
  if (length(p) >= 5 && p[4] == "Demand" && p[5] %in% c("Residential", "Commercial", "AFOFI")) {
    if (p[5] != "AFOFI") out <- c(out, paste(c(p[1:4], "Residential and Commercial"), collapse = "|"))
    out <- c(out, paste(c(p[1:4], "Residential and Commercial and AFOFI"), collapse = "|"))
  }
  out
}

rok_tech_fuel <- function(technology) {
  ifelse(grepl("^coal", technology), "coal",
         ifelse(grepl("^gas", technology), "gas",
                ifelse(grepl("^refined liquids", technology), "oil",
                       ifelse(grepl("^waste fuel", technology), "waste", NA_character_))))
}

# The fuel whose producers carry its carbon (rule 7) and the resource that is the market's own supply
rok_waste_fuel <- "waste fuel"

# Read the tables of kaist/rok/data
rok_read_tables <- function(dir = file.path(getwd(), "kaist/rok/data")) {
  rd <- function(f) utils::read.csv(file.path(dir, f), comment.char = "#", stringsAsFactors = FALSE, check.names = FALSE)
  list(rok_map = rd("rok_co2_map.csv"), carriers = rd("rok_carbon_carriers.csv"),
       owners = rd("kor_plant_owners_by_code.csv"), owner_vars = rd("owner_variables.csv"),
       shares = if (file.exists(file.path(dir, "kor_other_industry_minerals.csv"))) rd("kor_other_industry_minerals.csv") else NULL,
       waste_factors = if (file.exists(file.path(dir, "kor_waste_fuel_factors.csv"))) rd("kor_waste_fuel_factors.csv") else NULL,
       crosswalk = rd("inventory_crosswalk.csv"), nonco2_rules = rd("rok_nonco2_map.csv"), fgas_nodes = rd("rok_fgas_nodes.csv"),
       inventory_rows = rd("inventory_rows.csv"), explained = rd("inventory_explained.csv"))
}

# CO2 by technology without biogenic carbon, Mt CO2 (rule 2)
rok_nobio_by_tech <- function(co2_tech, co2_sector_nobio, region) {
  conv <- 44 / 12
  nb <- co2_sector_nobio[co2_sector_nobio$region == region, ]
  nb$sector <- rok_strip_decile(nb$sector)
  nb <- stats::aggregate(value ~ scenario + sector + year, data = nb, FUN = sum)
  names(nb)[names(nb) == "value"] <- "nobio"; nb$nobio <- nb$nobio * conv
  tb <- co2_tech[co2_tech$region == region, ]
  tb$sector <- rok_strip_decile(tb$sector)
  tb <- stats::aggregate(value ~ scenario + sector + subsector + technology + year, data = tb, FUN = sum)
  tb$mt <- tb$value * conv; tb$value <- NULL
  tb$jsec <- ifelse(grepl("^elec_", tb$sector) & !grepl("CCS", tb$sector), "electricity", tb$sector)
  tb$fossil <- grepl("^(coal|gas|refined liquids)", tb$technology) & !grepl("bio", tb$technology, ignore.case = TRUE)
  tb <- merge(tb, nb, by.x = c("scenario", "jsec", "year"), by.y = c("scenario", "sector", "year"), all.x = TRUE)
  tb$nobio[is.na(tb$nobio)] <- 0
  key <- paste(tb$scenario, tb$jsec, tb$year, sep = "\r")
  tb$co2 <- tb$mt
  for (k in unique(key)) {
    i <- which(key == k)
    diff <- tb$nobio[i[1]] - sum(tb$mt[i])
    if (abs(diff) < 1e-9) next
    sel <- i[!tb$fossil[i]]
    if (length(sel) == 0) sel <- i
    base <- sum(tb$mt[sel])
    w <- if (abs(base) > 1e-12) tb$mt[sel] / base else rep(1 / length(sel), length(sel))
    tb$co2[sel] <- tb$mt[sel] + diff * w
  }
  tb[, c("scenario", "sector", "subsector", "technology", "year", "co2")]
}

# The map row of rok_co2_map that applies to a technology: the most specific one
rok_rule_for <- function(rok_map, s, ss, t) {
  r <- rok_map[rok_map$sector == s & rok_map$subsector %in% c("*", ss) & rok_map$technology %in% c("*", t), , drop = FALSE]
  if (nrow(r) == 0) return(NULL)
  rank <- (r$subsector != "*") * 2 + (r$technology != "*")
  r[which.max(rank), , drop = FALSE]
}

# Main function. stock_map: the package's gathered co2_tech_map (sector, subsector, technology, var).
# Returns a data frame (scenario, region, var, year, value in Mt CO2) with the attribute "unmapped".
rok_co2_variables <- function(co2_tech, co2_sector_nobio, co2_resource, inputs_tech, co2_seq_tech = NULL,
                              stock_map, tables, region = "South Korea", carrier_scale = 1000) {
  conv <- 44 / 12
  tb <- rok_nobio_by_tech(co2_tech, co2_sector_nobio, region)
  rok_map <- tables$rok_map; carriers <- tables$carriers
  owners <- tables$owners[!is.na(tables$owners$share), ]
  shares <- if (is.null(tables$shares)) NULL else tables$shares[!is.na(tables$shares$share), ]
  sy <- if (is.null(shares)) numeric(0) else sort(unique(shares$year))
  owner_var <- stats::setNames(tables$owner_vars$iamc_variable, tables$owner_vars$code)
  stock <- split(stock_map$var, paste(stock_map$sector, stock_map$subsector, stock_map$technology, sep = "\r"))
  cin <- inputs_tech[inputs_tech$region == region & inputs_tech$input %in% carriers$input, ]
  cin$sector <- rok_strip_decile(cin$sector)
  ckey <- paste(cin$scenario, cin$sector, cin$subsector, cin$technology, cin$input, cin$year, sep = "\r")
  cval <- tapply(cin$value, ckey, sum)
  sval <- numeric(0)
  if (!is.null(co2_seq_tech) && nrow(co2_seq_tech) > 0) {
    sq <- co2_seq_tech[co2_seq_tech$region == region, ]
    sq$sector <- rok_strip_decile(sq$sector)
    sval <- tapply(sq$value * conv, paste(sq$scenario, sq$sector, sq$subsector, sq$technology, sq$year, sep = "\r"), sum)
  }
  oy <- sort(unique(owners$year))
  out_var <- character(0); out_scen <- character(0); out_year <- numeric(0); out_val <- numeric(0)
  put <- function(vars, scen, year, value) {
    out_var <<- c(out_var, vars); out_scen <<- c(out_scen, rep(scen, length(vars)))
    out_year <<- c(out_year, rep(year, length(vars))); out_val <<- c(out_val, rep(value, length(vars)))
  }
  unmapped <- list()
  rule_cache <- list()
  pool <- numeric(0)      # CO2 of the waste fuel's producers by scenario and year (rule 7)
  pool_var <- character(0)
  add_pool <- function(scen, y, v) {
    k <- paste(scen, y, sep = "\r")
    pool[k] <<- (if (is.na(pool[k])) 0 else pool[k]) + v
  }
  # The rules for one technology's CO2 (v, Mt CO2)
  apply_rule <- function(s, ss, t, y, v, scen) {
    tk <- paste(s, ss, t, sep = "\r")
    if (is.null(rule_cache[[tk]])) rule_cache[[tk]] <<- list(rule = rok_rule_for(rok_map, s, ss, t))
    rule <- rule_cache[[tk]]$rule
    if (is.null(rule)) {
      vars <- stock[[tk]]
      if (is.null(vars)) { unmapped[[length(unmapped) + 1]] <<- data.frame(sector = s, subsector = ss, technology = t, year = y, value = v); return(invisible()) }
      if (any(vars %in% c("NoReported", "noReported"))) return(invisible())
      put(vars, scen, y, v); return(invisible())
    }
    if (rule$rule == "map") {
      before <- !is.na(rule$first_year) && nzchar(as.character(rule$iamc_variable_before)) && y < as.numeric(rule$first_year)
      put(rok_var_chain(if (before) rule$iamc_variable_before else rule$iamc_variable), scen, y, v)
    } else if (rule$rule == "users") {
      add_pool(scen, y, v)
      pool_var[paste(scen, y, sep = "\r")] <<- rule$iamc_variable
    } else if (rule$rule == "owner") {
      f <- rok_tech_fuel(t)
      sh <- NULL
      if (!is.na(f)) {
        yy <- min(max(y, min(oy)), max(oy))
        sh <- owners[owners$fuel == f & owners$year == yy, ]
        if (nrow(sh) == 0 || sum(sh$share) <= 0) sh <- NULL
      }
      if (is.null(sh)) {
        put(rok_var_chain(rule$iamc_variable), scen, y, v)
      } else {
        for (j in seq_len(nrow(sh))) put(rok_var_chain(owner_var[[sh$code[j]]]), scen, y, v * sh$share[j] / sum(sh$share))
      }
    } else if (rule$rule == "share") {
      f <- rok_tech_fuel(t)
      rest <- v
      if (!is.na(f) && length(sy) > 0) {
        sh <- shares[shares$fuel == f & shares$year == min(max(y, min(sy)), max(sy)), ]
        for (j in seq_len(nrow(sh))) {
          part <- v * sh$share[j]
          put(rok_var_chain(owner_var[[sh$code[j]]]), scen, y, part); rest <- rest - part
        }
      }
      put(rok_var_chain(rule$iamc_variable), scen, y, rest)
    } else if (rule$rule == "carrier") {
      cap <- sval[paste(scen, s, ss, t, y, sep = "\r")]
      cap <- if (length(cap) == 0 || is.na(cap)) 0 else cap
      kept <- if ((v + cap) > 0) v / (v + cap) else 1
      rest <- v
      for (j in seq_len(nrow(carriers))) {
        q <- cval[paste(scen, s, ss, t, carriers$input[j], y, sep = "\r")]
        if (length(q) == 1 && !is.na(q) && q != 0) {
          pc <- q * carrier_scale * conv * kept
          put(rok_var_chain(carriers$iamc_variable[j]), scen, y, pc); rest <- rest - pc
        }
      }
      put(rok_var_chain(rule$iamc_variable), scen, y, rest)
    } else {
      stop("rok_co2_map: unknown rule ", rule$rule)
    }
    invisible()
  }
  for (n in seq_len(nrow(tb))) apply_rule(tb$sector[n], tb$subsector[n], tb$technology[n], tb$year[n], tb$co2[n], tb$scenario[n])
  rs <- co2_resource[co2_resource$region == region, ]
  # Rule 7: the waste fuel's own supply is a resource; its CO2 joins the producers' pool, which goes to the users
  if ("resource" %in% names(rs)) {
    wr <- rs[rs$resource == rok_waste_fuel, ]
    rs <- rs[rs$resource != rok_waste_fuel, ]
    if (nrow(wr) > 0) for (n in seq_len(nrow(wr))) add_pool(wr$scenario[n], wr$year[n], wr$value[n] * conv)
  }
  if (length(pool) > 0) {
    wf <- inputs_tech[inputs_tech$region == region & inputs_tech$input == rok_waste_fuel, ]
    wf$sector <- rok_strip_decile(wf$sector)
    fac <- tables$waste_factors
    factor_of <- function(sec, y) {
      d <- if (is.null(fac)) NULL else fac[fac$sector == sec, ]
      if (is.null(d) || nrow(d) == 0) return(25.0)
      d$carbon_tC_per_TJ[which.min(abs(d$year - min(max(y, min(d$year)), max(d$year))))]
    }
    for (k in names(pool)) {
      sc <- strsplit(k, "\r", fixed = TRUE)[[1]]; y <- as.numeric(sc[2])
      u <- wf[wf$scenario == sc[1] & wf$year == y & wf$value > 0, ]
      if (nrow(u) > 0) u <- stats::aggregate(value ~ sector + subsector + technology, data = u, FUN = sum)
      w <- if (nrow(u) > 0) u$value * vapply(u$sector, factor_of, numeric(1), y = y) else numeric(0)
      if (length(w) == 0 || sum(w) <= 0) {
        if (abs(pool[[k]]) > 1e-9) put(rok_var_chain(if (is.na(pool_var[k])) "Emissions|CO2|Energy|Demand|Industry|Other Sector" else pool_var[[k]]), sc[1], y, pool[[k]])
        next
      }
      for (j in seq_len(nrow(u))) apply_rule(u$sector[j], u$subsector[j], u$technology[j], y, pool[[k]] * w[j] / sum(w), sc[1])
    }
  }
  if (nrow(rs) > 0) {
    ra <- stats::aggregate(value ~ scenario + year, data = rs, FUN = sum)
    for (n in seq_len(nrow(ra))) put(rok_var_chain("Emissions|CO2|Energy|Supply|Fugitive"), ra$scenario[n], ra$year[n], ra$value[n] * conv)
  }
  res <- stats::aggregate(value ~ scenario + var + year, data = data.frame(scenario = out_scen, var = out_var, year = out_year, value = out_val), FUN = sum)
  res$region <- region
  res <- res[, c("scenario", "region", "var", "year", "value")]
  attr(res, "unmapped") <- if (length(unmapped) > 0) do.call(rbind, unmapped) else NULL
  res
}

# Sum the variables by the crosswalk and set them beside the inventory, by gas and group.
# vars: data frame (scenario, var, year, value) in the units of the report; the crosswalk's weight converts to Mt CO2-eq.
# inventory: data frame (gas, inventory_code, year, value in Mt CO2-eq). tol_abs: Mt, by gas ("other" = the rest).
rok_inventory_check <- function(vars, crosswalk, inventory, tol_abs = c(CO2 = 0.5, GHG = 0.5, other = 0.05), tol_rel = 0.01, explained = NULL) {
  out <- list()
  keys <- unique(crosswalk[, c("gas", "group")])
  val <- tapply(vars$value, paste(vars$scenario, vars$var, vars$year, sep = "\r"), sum)
  for (n in seq_len(nrow(keys))) {
    cw <- crosswalk[crosswalk$gas == keys$gas[n] & crosswalk$group == keys$group[n], ]
    codes <- unique(cw$inventory_code)
    vw <- unique(cw[!is.na(cw$iamc_variable) & nzchar(cw$iamc_variable), c("iamc_variable", "weight")])
    iv <- inventory[inventory$gas == keys$gas[n] & inventory$inventory_code %in% codes, ]
    for (scen in unique(vars$scenario)) for (y in sort(unique(vars$year))) {
      iy <- iv[iv$year == y, ]
      if (nrow(iy) != length(codes)) next
      r <- val[paste(scen, vw$iamc_variable, y, sep = "\r")]
      r[is.na(r)] <- 0
      out[[length(out) + 1]] <- data.frame(scenario = scen, gas = keys$gas[n], group = keys$group[n], year = y,
                                           inventory = sum(iy$value), report = sum(r * as.numeric(vw$weight)), stringsAsFactors = FALSE)
    }
  }
  r <- do.call(rbind, out)
  r$diff <- r$report - r$inventory
  ta <- ifelse(r$gas %in% names(tol_abs), tol_abs[r$gas], tol_abs[["other"]])
  r$within <- abs(r$diff) <= pmax(ta, tol_rel * abs(r$inventory))
  r$explained <- FALSE
  r$note <- ""
  if (!is.null(explained) && nrow(explained) > 0) {
    k <- match(paste(r$gas, r$group, r$year), paste(explained$gas, explained$group, explained$year))
    listed <- !is.na(k)
    r$explained[listed & !r$within] <- TRUE
    r$note[listed & !r$within] <- explained$reason[k[listed & !r$within]]
    r$note[listed & r$within] <- "listed as explained, now within the tolerance"
  }
  r
}

# ------------------------------------------------------------------------------
# Into the report
# ------------------------------------------------------------------------------
# A wide report has the columns Model, Scenario, Region, Variable, Unit and one
# column per year. The functions below work on one region and carry the change
# to the `world` rows, so that the world stays the sum of its regions.

rok_year_cols <- function(report) names(report)[grepl("^[0-9]{4}$", names(report))]

# Variables of rok_co2_variables() as a matrix (variable x year) for one scenario.
rok_var_matrix <- function(vars, scenario, years) {
  v <- vars[vars$scenario == scenario & as.character(vars$year) %in% years, ]
  m <- matrix(0, nrow = length(unique(v$var)), ncol = length(years), dimnames = list(sort(unique(v$var)), years))
  m[cbind(v$var, as.character(v$year))] <- v$value
  m
}

# Replace the region's "Emissions|CO2|..." rows by the variables of rok_co2_variables().
# Rows under AFOLU are kept; the total "Emissions|CO2" is the new sum plus the AFOLU row.
# A variable the module gives and the report did not have is added when the template has it.
# Returns the report with the attribute "changes" (variable, year, old, new) and "skipped".
rok_replace_co2 <- function(report, vars, region, template_vars, world = "World") {
  yrs <- rok_year_cols(report)
  top <- "Emissions|CO2"; afolu <- "Emissions|CO2|AFOLU"
  is_co2 <- (report$Variable == top | startsWith(report$Variable, paste0(top, "|"))) & !grepl("|AFOLU", report$Variable, fixed = TRUE)
  changes <- list(); skipped <- character(0); add <- list()
  for (scen in unique(report$Scenario[report$Region == region])) {
    m <- rok_var_matrix(vars, scen, yrs)
    if (nrow(m) == 0) stop("rok_replace_co2: no variables for scenario '", scen, "'", call. = FALSE)
    skipped <- union(skipped, setdiff(rownames(m), template_vars))
    here <- report$Region == region & report$Scenario == scen
    old_vars <- report$Variable[here & is_co2]
    target <- union(old_vars, intersect(rownames(m), template_vars))
    af <- report[here & report$Variable == afolu, yrs, drop = FALSE]
    af <- if (nrow(af) == 1) as.numeric(af[1, ]) else rep(0, length(yrs))
    model <- report$Model[here][1]
    for (v in target) {
      new <- if (v %in% rownames(m)) m[v, ] else rep(0, length(yrs))
      if (v == top) new <- new + af
      i <- which(here & report$Variable == v)
      old <- if (length(i) == 1) as.numeric(report[i, yrs]) else rep(0, length(yrs))
      if (length(i) == 1) {
        report[i, yrs] <- as.list(new)
      } else {
        add[[length(add) + 1]] <- data.frame(Model = model, Scenario = scen, Region = region, Variable = v, Unit = "Mt CO2/yr",
                                             as.list(stats::setNames(new, yrs)), check.names = FALSE, stringsAsFactors = FALSE)
      }
      w <- which(report$Region == world & report$Scenario == scen & report$Variable == v)
      if (length(w) == 1) {
        report[w, yrs] <- as.list(as.numeric(report[w, yrs]) + new - old)
      } else if (world %in% report$Region && any(abs(new - old) > 0)) {
        add[[length(add) + 1]] <- data.frame(Model = model, Scenario = scen, Region = world, Variable = v, Unit = "Mt CO2/yr",
                                             as.list(stats::setNames(new - old, yrs)), check.names = FALSE, stringsAsFactors = FALSE)
      }
      changes[[length(changes) + 1]] <- data.frame(scenario = scen, variable = v, year = as.numeric(yrs), old = old, new = new)
    }
  }
  if (length(add) > 0) report <- rbind(report, do.call(rbind, add)[, names(report)])
  attr(report, "changes") <- do.call(rbind, changes)
  attr(report, "skipped") <- skipped
  report
}
