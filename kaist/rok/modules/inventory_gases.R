################################################################################
# GCAM-ROK: CH4, N2O, F-gases and the Kyoto gas rows by inventory category
#
# Same idea as inventory_co2.R for the other gases of one region.
#   CH4, N2O  rok_nonco2_variables() follows gcamreport::get_nonco2_emissions()
#             (emissions by subsector, the package's map, resource production);
#             sectors named in data/rok_nonco2_map.csv go to the node of their
#             inventory category instead (fuel combustion of iron and steel is
#             1.A.2, not an industrial process).
#   F-gases   the gas totals (HFC, PFC, SF6) as the package reports them, NF3
#             (not among the package's gases), the node of the Kyoto tree each
#             source belongs to (data/rok_fgas_nodes.csv), and their sum in
#             CO2-eq (Emissions|F-Gases, with NF3 as in the inventory).
#   Kyoto     every node is the sum of the gases at that node:
#             Kyoto|X = CO2|X + GWP x CH4|X + GWP x N2O|X + F-gases booked in X.
# All functions are data in, data out. GWP: the package's table (AR5 by default).
################################################################################

rok_gas_family <- function(ghg) sub("_.*$", "", ghg)

# Emissions by subsector with the package's keys: sector without the income decile, subsector only
# where the map names one, fires and waste treatment with their normalised subsector.
rok_nonco2_rows <- function(nonco2_sub, map_subsectors, region, gases) {
  d <- nonco2_sub[nonco2_sub$region == region & rok_gas_family(nonco2_sub$ghg) %in% gases, ]
  fire <- grepl("UnmanagedLand", d$sector) & grepl("ForestFire|GrasslandFires", d$subsector)
  waste <- grepl("urban processes", d$sector) & grepl("landfills|wastewater|waste_incineration", d$subsector)
  d$key_sub <- ifelse(d$subsector %in% map_subsectors, d$subsector, NA_character_)
  d$key_sub[fire] <- ifelse(grepl("ForestFire", d$subsector[fire]), "ForestFire", "GrasslandFires")
  d$key_sub[waste] <- ifelse(grepl("landfills", d$subsector[waste]), "landfills",
                             ifelse(grepl("wastewater", d$subsector[waste]), "wastewater", "waste_incineration"))
  d$sector[!fire & !waste] <- sub("_d.*$", "", d$sector[!fire & !waste])
  d$k <- ifelse(is.na(d$key_sub), "\r", d$key_sub)
  a <- stats::aggregate(value ~ scenario + sector + k + ghg + year, data = d, FUN = sum)
  a$key_sub <- ifelse(a$k == "\r", NA_character_, a$k)
  a
}

# CH4 and N2O variables of one region, in the package's units (Mt CH4, kt N2O).
# rules: data/rok_nonco2_map.csv (sector, subsector or *, gas or *, node); NULL = the package's map alone.
rok_nonco2_variables <- function(nonco2_sub, nonco2_resource, sector_map, resource_map, rules, template_vars,
                                 region = "South Korea", gases = c("CH4", "N2O")) {
  a <- rok_nonco2_rows(nonco2_sub, unique(sector_map$subsector), region, gases)
  sm <- sector_map[rok_gas_family(sector_map$ghg) %in% gases, ]
  smk <- paste(sm$ghg, sm$sector, ifelse(is.na(sm$subsector), "\r", sm$subsector), sep = "\t")
  by_key <- split(seq_len(nrow(sm)), smk)
  conv <- tapply(as.numeric(sm$unit_conv), sm$ghg, function(x) x[1])
  out <- list(); miss <- character(0)
  for (n in seq_len(nrow(a))) {
    g <- a$ghg[n]; fam <- rok_gas_family(g)
    r <- if (is.null(rules)) integer(0) else
      which(rules$sector == a$sector[n] & (rules$subsector == "*" | (!is.na(a$key_sub[n]) & rules$subsector == a$key_sub[n])) &
              (rules$gas == "*" | rules$gas == fam))
    r <- r[order(rules$subsector[r] == "*", rules$gas[r] == "*")]
    if (length(r) > 0) {
      top <- paste0("Emissions|", fam)
      leaf <- paste(top, rules$node[r[1]], sep = "|")
      vars <- rok_var_chain(leaf)
      if (!is.na(a$key_sub[n]) && a$key_sub[n] == "biomass" && paste0(leaf, "|Biomass") %in% template_vars) vars <- c(vars, paste0(leaf, "|Biomass"))
      out[[length(out) + 1]] <- data.frame(scenario = a$scenario[n], var = vars, year = a$year[n], value = a$value[n] * conv[[g]], stringsAsFactors = FALSE)
      next
    }
    i <- by_key[[paste(g, a$sector[n], a$k[n], sep = "\t")]]
    if (is.null(i)) { miss <- union(miss, paste(g, a$sector[n], a$key_sub[n], sep = "; ")); next }
    keep <- i[!is.na(sm$var[i]) & sm$var[i] != "NoReported"]
    if (length(keep) > 0)
      out[[length(out) + 1]] <- data.frame(scenario = a$scenario[n], var = sm$var[keep], year = a$year[n],
                                           value = a$value[n] * as.numeric(sm$unit_conv[keep]), stringsAsFactors = FALSE)
  }
  if (length(miss) > 0) stop("rok_nonco2_variables: no row in the package's map for: ", paste(utils::head(miss, 8), collapse = " | "), call. = FALSE)
  rs <- nonco2_resource[nonco2_resource$region == region & rok_gas_family(nonco2_resource$ghg) %in% gases, ]
  if (nrow(rs) > 0) {
    rs <- stats::aggregate(value ~ scenario + resource + ghg + year, data = rs, FUN = sum)
    j <- merge(rs, resource_map[, c("ghg", "resource", "unit_conv", "var")], by = c("ghg", "resource"))
    lost <- unique(rs[!paste(rs$ghg, rs$resource) %in% paste(resource_map$ghg, resource_map$resource), c("ghg", "resource")])
    if (nrow(lost) > 0) stop("rok_nonco2_variables: resource without a row in the package's map: ", paste(lost$resource, collapse = ", "), call. = FALSE)
    j <- j[!is.na(j$var) & j$var != "NoReported", ]
    if (nrow(j) > 0) out[[length(out) + 1]] <- data.frame(scenario = j$scenario, var = j$var, year = j$year, value = j$value * as.numeric(j$unit_conv), stringsAsFactors = FALSE)
  }
  res <- stats::aggregate(value ~ scenario + var + year, data = do.call(rbind, out), FUN = sum)
  res$region <- region
  res[, c("scenario", "region", "var", "year", "value")]
}

# F-gases of one region. gwp: data frame (gas, GWP in Mt CO2-eq per kt) for every gas to count.
# nodes: data/rok_fgas_nodes.csv (sector, subsector or *, family, inventory_code, node).
# Returns a list: totals (scenario, var, year, value in the package's units; NF3 in kt),
# kyoto (scenario, var, year, value in Mt CO2-eq) with every source booked in its node and the parents,
# and sum_co2e (Emissions|F-Gases, Mt CO2-eq, every gas of gwp).
rok_fgas <- function(nonco2_sub, extra = NULL, gwp, nodes, region = "South Korea") {
  d <- nonco2_sub[nonco2_sub$region == region, c("scenario", "sector", "subsector", "ghg", "year", "value")]
  if (!is.null(extra) && nrow(extra) > 0) {
    names(extra)[names(extra) == "GHG"] <- "ghg"
    d <- rbind(d, extra[extra$region == region, c("scenario", "sector", "subsector", "ghg", "year", "value")])
  }
  d <- d[d$ghg %in% gwp$gas, ]
  d$sector <- sub("_d.*$", "", d$sector)
  d$family <- ifelse(grepl("^HFC", d$ghg), "HFC", ifelse(d$ghg %in% c("CF4", "C2F6"), "PFC", d$ghg))
  d$co2e <- d$value * gwp$GWP[match(d$ghg, gwp$gas)]
  d <- stats::aggregate(cbind(value, co2e) ~ scenario + sector + subsector + ghg + family + year, data = d, FUN = sum)
  node_of <- function(s, ss, fam) {
    i <- which(nodes$sector == s & (nodes$subsector == ss | nodes$subsector == "*") & (nodes$family == fam | nodes$family == "*"))
    if (length(i) == 0) NA_character_ else nodes$node[i[order(nodes$subsector[i] == "*", nodes$family[i] == "*")][1]]
  }
  src <- unique(d[, c("sector", "subsector", "family")])
  src$node <- mapply(node_of, src$sector, src$subsector, src$family)
  lost <- src[is.na(src$node), ]
  if (nrow(lost) > 0) stop("rok_fgas: no node in rok_fgas_nodes.csv for: ", paste(paste(lost$sector, lost$subsector, lost$family, sep = "; "), collapse = " | "), call. = FALSE)
  d <- merge(d, src, by = c("sector", "subsector", "family"))
  ky <- list()
  for (nd in unique(d$node)) {
    x <- stats::aggregate(co2e ~ scenario + year, data = d[d$node == nd, ], FUN = sum)
    for (v in rok_var_chain(paste("Emissions|Kyoto Gases", nd, sep = "|"))) ky[[length(ky) + 1]] <- data.frame(scenario = x$scenario, var = v, year = x$year, value = x$co2e, stringsAsFactors = FALSE)
  }
  kyoto <- stats::aggregate(value ~ scenario + var + year, data = do.call(rbind, ky), FUN = sum)
  one <- function(fam, var, div) {
    x <- d[d$family == fam, ]
    if (nrow(x) == 0) return(NULL)
    x <- stats::aggregate(cbind(value, co2e) ~ scenario + year, data = x, FUN = sum)
    data.frame(scenario = x$scenario, var = var, year = x$year, value = if (is.na(div)) x$value else x$co2e / div, stringsAsFactors = FALSE)
  }
  g <- function(gas) gwp$GWP[gwp$gas == gas]
  totals <- rbind(one("HFC", "Emissions|HFC", g("HFC134a")), one("PFC", "Emissions|PFC", g("CF4")), one("SF6", "Emissions|SF6", NA), one("NF3", "Emissions|NF3", NA))
  by_node <- stats::aggregate(co2e ~ scenario + node + family + year, data = d, FUN = sum)
  all_gases <- stats::aggregate(co2e ~ scenario + year, data = d, FUN = sum)
  sum_co2e <- data.frame(scenario = all_gases$scenario, var = "Emissions|F-Gases", year = all_gases$year, value = all_gases$co2e, stringsAsFactors = FALSE)
  list(totals = totals, kyoto = kyoto, by_node = by_node, sum_co2e = sum_co2e)
}

# Kyoto variables as the sum of the gases at each node, Mt CO2-eq. co2, ch4, n2o: data frames
# (scenario, var, year, value) in the package's units; fgas_kyoto from rok_fgas().
rok_kyoto_variables <- function(co2, ch4, n2o, fgas_kyoto, gwp_ch4, gwp_n2o) {
  part <- function(d, prefix, f) {
    d <- d[d$var == prefix | startsWith(d$var, paste0(prefix, "|")), ]
    if (nrow(d) == 0) return(NULL)
    data.frame(scenario = d$scenario, var = paste0("Emissions|Kyoto Gases", substring(d$var, nchar(prefix) + 1)), year = d$year, value = d$value * f,
               stringsAsFactors = FALSE)
  }
  x <- rbind(part(co2, "Emissions|CO2", 1), part(ch4, "Emissions|CH4", gwp_ch4), part(n2o, "Emissions|N2O", gwp_n2o / 1000),
             fgas_kyoto[, c("scenario", "var", "year", "value")])
  stats::aggregate(value ~ scenario + var + year, data = x, FUN = sum)
}

# Replace the region's rows of one gas ("Emissions|CH4", ...) by the module's variables; the same
# change goes to the world rows. A variable the report did not have is added when the template has it.
rok_replace_gas <- function(report, vars, region, prefix, unit, template_vars, world = "World") {
  yrs <- rok_year_cols(report)
  mine <- report$Variable == prefix | startsWith(report$Variable, paste0(prefix, "|"))
  changes <- list(); add <- list()
  for (scen in unique(report$Scenario[report$Region == region])) {
    m <- rok_var_matrix(vars, scen, yrs)
    here <- report$Region == region & report$Scenario == scen
    target <- union(report$Variable[here & mine], intersect(rownames(m), template_vars))
    model <- report$Model[here][1]
    for (v in target) {
      new <- if (v %in% rownames(m)) m[v, ] else rep(0, length(yrs))
      i <- which(here & report$Variable == v)
      old <- if (length(i) == 1) as.numeric(report[i, yrs]) else rep(0, length(yrs))
      if (max(abs(new - old)) < 1e-12) next
      if (length(i) == 1) report[i, yrs] <- as.list(new) else
        add[[length(add) + 1]] <- data.frame(Model = model, Scenario = scen, Region = region, Variable = v, Unit = unit,
                                             as.list(stats::setNames(new, yrs)), check.names = FALSE, stringsAsFactors = FALSE)
      w <- which(report$Region == world & report$Scenario == scen & report$Variable == v)
      if (length(w) == 1) report[w, yrs] <- as.list(as.numeric(report[w, yrs]) + new - old) else if (world %in% report$Region)
        add[[length(add) + 1]] <- data.frame(Model = model, Scenario = scen, Region = world, Variable = v, Unit = unit,
                                             as.list(stats::setNames(new - old, yrs)), check.names = FALSE, stringsAsFactors = FALSE)
      changes[[length(changes) + 1]] <- data.frame(scenario = scen, variable = v, year = as.numeric(yrs), old = old, new = new)
    }
  }
  if (length(add) > 0) report <- rbind(report, do.call(rbind, add)[, names(report)])
  attr(report, "changes") <- if (length(changes) > 0) do.call(rbind, changes) else NULL
  attr(report, "skipped") <- setdiff(unique(vars$var), template_vars)
  report
}

# Kyoto rows of the region rebuilt from the rows of the report: for every node X that the tree of a gas
# has in the template, Kyoto|X = CO2|X + GWP x CH4|X + GWP x N2O|X + the F-gases booked in X.
# Nodes that only the Kyoto tree has are left as the package wrote them.
rok_rebuild_kyoto <- function(report, fgas_kyoto, region, template_vars, gwp_ch4, gwp_n2o, world = "World") {
  yrs <- rok_year_cols(report)
  ktop <- "Emissions|Kyoto Gases"
  gas <- c(`Emissions|CO2` = 1, `Emissions|CH4` = gwp_ch4, `Emissions|N2O` = gwp_n2o / 1000)
  suffix <- function(v, top) substring(v, nchar(top) + 1)
  has_node <- function(sfx) any(paste0(names(gas), sfx) %in% template_vars)
  changes <- list(); add <- list()
  for (scen in unique(report$Scenario[report$Region == region])) {
    here <- report$Region == region & report$Scenario == scen
    val <- function(v) { i <- which(here & report$Variable == v); if (length(i) == 1) as.numeric(report[i, yrs]) else rep(0, length(yrs)) }
    fm <- rok_var_matrix(fgas_kyoto, scen, yrs)
    cand <- report$Variable[here & (report$Variable == ktop | startsWith(report$Variable, paste0(ktop, "|")))]
    for (top in names(gas)) {
      v <- report$Variable[here & (report$Variable == top | startsWith(report$Variable, paste0(top, "|")))]
      cand <- union(cand, paste0(ktop, suffix(v, top)))
    }
    stray <- rownames(fm)[!(rownames(fm) == ktop | startsWith(rownames(fm), paste0(ktop, "|")))]
    if (length(stray) > 0) stop("rok_rebuild_kyoto: F-gas rows outside the Kyoto tree: ", paste(stray, collapse = "; "), call. = FALSE)
    cand <- intersect(union(cand, rownames(fm)), template_vars)
    model <- report$Model[here][1]
    for (k in cand) {
      sfx <- suffix(k, ktop)
      if (!has_node(sfx) && !(k %in% rownames(fm))) next
      new <- Reduce(`+`, lapply(names(gas), function(top) val(paste0(top, sfx)) * gas[[top]])) + (if (k %in% rownames(fm)) fm[k, ] else 0)
      i <- which(here & report$Variable == k)
      old <- if (length(i) == 1) as.numeric(report[i, yrs]) else rep(0, length(yrs))
      if (max(abs(new - old)) < 1e-9) next
      if (length(i) == 1) report[i, yrs] <- as.list(new) else
        add[[length(add) + 1]] <- data.frame(Model = model, Scenario = scen, Region = region, Variable = k, Unit = "Mt CO2-equiv/yr",
                                             as.list(stats::setNames(new, yrs)), check.names = FALSE, stringsAsFactors = FALSE)
      w <- which(report$Region == world & report$Scenario == scen & report$Variable == k)
      if (length(w) == 1) report[w, yrs] <- as.list(as.numeric(report[w, yrs]) + new - old) else if (world %in% report$Region)
        add[[length(add) + 1]] <- data.frame(Model = model, Scenario = scen, Region = world, Variable = k, Unit = "Mt CO2-equiv/yr",
                                             as.list(stats::setNames(new - old, yrs)), check.names = FALSE, stringsAsFactors = FALSE)
      changes[[length(changes) + 1]] <- data.frame(scenario = scen, variable = k, year = as.numeric(yrs), old = old, new = new)
    }
  }
  if (length(add) > 0) report <- rbind(report, do.call(rbind, add)[, names(report)])
  attr(report, "changes") <- if (length(changes) > 0) do.call(rbind, changes) else NULL
  report
}

# The package's Kyoto rows leave out two sources that its gas rows have: the CO2 of resource production (flaring
# and venting at oil, gas and coal production; Energy|Supply|Fugitive) and the CH4 and N2O of agricultural waste
# burning. With them the Kyoto total of every region equals the sum of its gases. Add both for the regions whose
# Kyoto rows are not rebuilt (every region but `skip`), and to the world. Returns the report with the attribute
# "added" (Mt CO2-eq by year, all regions: resource, burning).
rok_kyoto_add_left_out <- function(report, co2_resource, nonco2_sub, sector_map, gwp_ch4, gwp_n2o, skip, template_vars, world = "World") {
  yrs <- rok_year_cols(report)
  ktop <- "Emissions|Kyoto Gases"
  parts <- list()
  d <- co2_resource[!co2_resource$region %in% c(skip, world) & as.character(co2_resource$year) %in% yrs, ]
  if (nrow(d) > 0) {
    a <- stats::aggregate(value ~ scenario + region + year, data = d, FUN = sum)
    for (v in rok_var_chain(paste0(ktop, "|Energy|Supply|Fugitive")))
      parts[[length(parts) + 1]] <- data.frame(scenario = a$scenario, region = a$region, var = v, year = a$year, value = a$value * 44 / 12, what = "resource", stringsAsFactors = FALSE)
  }
  b <- nonco2_sub[!nonco2_sub$region %in% c(skip, world) & nonco2_sub$ghg %in% c("CH4_AWB", "N2O_AWB") & as.character(nonco2_sub$year) %in% yrs, ]
  if (nrow(b) > 0) {
    b$sector <- sub("_d.*$", "", b$sector)
    b$k <- ifelse(b$subsector %in% unique(sector_map$subsector), b$subsector, "\r")
    b <- stats::aggregate(value ~ scenario + region + sector + k + ghg + year, data = b, FUN = sum)
    sm <- sector_map[sector_map$ghg %in% c("CH4_AWB", "N2O_AWB") & !is.na(sector_map$var) & sector_map$var != "NoReported", c("ghg", "sector", "subsector", "var")]
    sm$k <- ifelse(is.na(sm$subsector), "\r", sm$subsector)
    j <- merge(b, sm[, c("ghg", "sector", "k", "var")], by = c("ghg", "sector", "k"))
    if (nrow(j) > 0) {
      fam <- rok_gas_family(j$ghg)
      parts[[length(parts) + 1]] <- data.frame(scenario = j$scenario, region = j$region, var = paste0(ktop, substring(j$var, nchar("Emissions|CH4") + 1)),
                                               year = j$year, value = j$value * ifelse(fam == "CH4", gwp_ch4, gwp_n2o), what = "burning", stringsAsFactors = FALSE)
    }
  }
  zero <- stats::setNames(rep(0, length(yrs)), yrs)
  added <- list(resource = zero, burning = zero)
  if (length(parts) == 0) { attr(report, "added") <- added; return(report) }
  x <- do.call(rbind, parts)
  x <- x[x$var %in% template_vars, ]
  for (w in names(added)) { t <- x[x$what == w & x$var == ktop, ]; if (nrow(t) > 0) { s <- tapply(t$value, as.character(t$year), sum); added[[w]][names(s)] <- s } }
  x <- stats::aggregate(value ~ scenario + region + var + year, data = x, FUN = sum)
  if (world %in% report$Region) {
    wsum <- stats::aggregate(value ~ scenario + var + year, data = x, FUN = sum); wsum$region <- world
    x <- rbind(x, wsum[, names(x)])
  }
  key <- paste(report$Scenario, report$Region, report$Variable, sep = "\r")
  add <- list()
  for (k in unique(paste(x$scenario, x$region, x$var, sep = "\r"))) {
    r <- x[paste(x$scenario, x$region, x$var, sep = "\r") == k, ]
    v <- zero; v[as.character(r$year)] <- r$value
    i <- which(key == k)
    if (length(i) == 1) report[i, yrs] <- as.list(as.numeric(report[i, yrs]) + v)
    else if (r$region[1] %in% report$Region)
      add[[length(add) + 1]] <- data.frame(Model = report$Model[report$Region == r$region[1]][1], Scenario = r$scenario[1], Region = r$region[1], Variable = r$var[1],
                                           Unit = "Mt CO2-equiv/yr", as.list(v), check.names = FALSE, stringsAsFactors = FALSE)
  }
  if (length(add) > 0) report <- rbind(report, do.call(rbind, add)[, names(report)])
  attr(report, "added") <- added
  report
}

# CO2 of land use and land-use change at its own nodes. The package reports it at "Emissions|CO2|AFOLU" only; the
# template has "Emissions|CO2|AFOLU|Land" and, below it, "Land Use and Land-Use Change" for it, and the Kyoto tree
# needs the rows there. Land = AFOLU less the other CO2 rows of the template one level below AFOLU.
# Returns (scenario, var, year, value) for both rows.
ROK_LAND_ROWS <- c("Emissions|CO2|AFOLU|Land", "Emissions|CO2|AFOLU|Land|Land Use and Land-Use Change")
rok_afolu_land <- function(report, region, template_vars) {
  top <- "Emissions|CO2|AFOLU"; land <- ROK_LAND_ROWS[1]
  yrs <- rok_year_cols(report)
  out <- list()
  for (scen in unique(report$Scenario[report$Region == region])) {
    here <- report$Region == region & report$Scenario == scen
    total <- report[here & report$Variable == top, yrs, drop = FALSE]
    if (nrow(total) != 1) next
    other <- here & grepl("^Emissions\\|CO2\\|AFOLU\\|[^|]+$", report$Variable) & report$Variable != land & report$Variable %in% template_vars
    v <- as.numeric(total[1, ]) - colSums(as.matrix(report[other, yrs, drop = FALSE]))
    for (lv in ROK_LAND_ROWS) out[[length(out) + 1]] <- data.frame(scenario = scen, var = lv, year = as.numeric(yrs), value = v, stringsAsFactors = FALSE)
  }
  do.call(rbind, out)
}

# Land-use CO2 of one region by the inventory's coverage, Mt CO2: the model's land-use change (query "LUC emissions
# by region", MtC) and the adjustment gas of KAIST LULUCF (CO2_LULUCF_adj; query "LULUCF inventory adjustment by
# region", MtC; NULL when the run has none). Returns (scenario, year, luc, adjustment).
rok_lulucf <- function(luc, adjustment, region) {
  one <- function(d, name) {
    if (is.null(d) || nrow(d) == 0) return(NULL)
    d <- d[d$region == region, ]
    if (nrow(d) == 0) return(NULL)
    a <- stats::aggregate(value ~ scenario + year, data = d, FUN = sum)
    a[[name]] <- a$value * 44 / 12
    a[, c("scenario", "year", name)]
  }
  l <- one(luc, "luc"); a <- one(adjustment, "adjustment")
  if (is.null(l)) return(NULL)
  if (is.null(a)) { l$adjustment <- 0; return(l) }
  m <- merge(l, a, by = c("scenario", "year"), all.x = TRUE)
  m$adjustment[is.na(m$adjustment)] <- 0
  m
}

# Add `delta` (named by year) to one row of the region and to the same row of the world; the row is made when the
# report does not have it.
rok_add_to_row <- function(report, scenario, region, variable, unit, delta, world = "World") {
  yrs <- rok_year_cols(report)
  d <- stats::setNames(rep(0, length(yrs)), yrs); d[names(delta)[names(delta) %in% yrs]] <- delta[names(delta) %in% yrs]
  for (rg in intersect(c(region, world), unique(report$Region))) {
    i <- which(report$Region == rg & report$Scenario == scenario & report$Variable == variable)
    if (length(i) == 1) report[i, yrs] <- as.list(as.numeric(report[i, yrs]) + d) else
      report <- rbind(report, data.frame(Model = report$Model[report$Region == rg][1], Scenario = scenario, Region = rg, Variable = variable, Unit = unit,
                                         as.list(d), check.names = FALSE, stringsAsFactors = FALSE)[, names(report)])
  }
  report
}

# The inventory adjustment in the rows that hold land-use CO2: the rows module b9 of kaist/kmip names and its own row,
# the Kyoto row by the inventory's coverage, and the gross rows (a sink is a removal, a source an emission).
rok_lulucf_adjust <- function(report, lulucf, region, world = "World") {
  rows <- c("Emissions|CO2|AFOLU", "Emissions|CO2|AFOLU [NGHGI]", "Emissions|CO2", "Emissions|Kyoto Gases|AFOLU",
            "Emissions|Kyoto Gases|AFOLU [NGHGI]", "Emissions|Kyoto Gases")
  has <- function(scen, v) any(report$Region == region & report$Scenario == scen & report$Variable == v)
  for (scen in unique(lulucf$scenario)) {
    x <- lulucf[lulucf$scenario == scen, ]
    d <- stats::setNames(x$adjustment, as.character(x$year))
    for (v in rows) if (has(scen, v))
      report <- rok_add_to_row(report, scen, region, v, if (grepl("Kyoto", v)) "Mt CO2-equiv/yr" else "Mt CO2/yr", d, world)
    for (v in c("Gross Removals|CO2|AFOLU", "Gross Removals|CO2")) if (has(scen, v))
      report <- rok_add_to_row(report, scen, region, v, "Mt CO2/yr", pmax(-d, 0), world)
    for (v in c("Gross Emissions|CO2|AFOLU", "Gross Emissions|CO2")) if (has(scen, v))
      report <- rok_add_to_row(report, scen, region, v, "Mt CO2/yr", pmax(d, 0), world)
    report <- rok_add_to_row(report, scen, region, "Emissions|CO2|AFOLU|LULUCF Inventory Adjustment", "Mt CO2/yr", d, world)
  }
  report
}

# Land rows after the adjustment: CO2 of land as rok_afolu_land() gives it, and the same change in the Kyoto rows.
rok_lulucf_into_land <- function(report, region, template_vars, world = "World") {
  land <- rok_afolu_land(report, region, template_vars)
  if (is.null(land)) return(report)
  yrs <- rok_year_cols(report)
  for (scen in unique(land$scenario)) for (lv in intersect(ROK_LAND_ROWS, template_vars)) {
    x <- land[land$scenario == scen & land$var == lv, ]
    i <- which(report$Region == region & report$Scenario == scen & report$Variable == lv)
    old <- if (length(i) == 1) as.numeric(report[i, yrs]) else rep(0, length(yrs))
    d <- stats::setNames(x$value[match(yrs, as.character(x$year))] - old, yrs)
    if (max(abs(d)) < 1e-12) next
    report <- rok_add_to_row(report, scen, region, lv, "Mt CO2/yr", d, world)
    report <- rok_add_to_row(report, scen, region, sub("^Emissions\\|CO2", "Emissions|Kyoto Gases", lv), "Mt CO2-equiv/yr", d, world)
  }
  report
}
