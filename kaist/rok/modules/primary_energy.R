# Primary energy of the region from what it consumes (direct equivalent).
#
# The package's query ("primary energy consumption with CCS by region (direct equivalent)") traces final energy back
# through each sector's average input coefficients, inputs per unit of the sector's own output. Electricity, heat and
# refinery co-products that other sectors make as secondary outputs then get the fuel mix of the sector that sells the
# good, and that fuel is counted a second time (South Korea 2021: nuclear and renewables +8.9%, total +5%). Here the
# region's primary energy is what enters its energy system:
#   fossil fuels and bioenergy   the region's supply of the primary goods (regional oil, coal, natural gas, biomass, ...),
#                                less the refined products it exports, at their energy content as energy balances
#                                subtract exports; international bunkers stay, as the template's Final Energy holds them
#   waste fuel                   the waste the inventory books as fossil fuel, where it is burned (Primary Energy|Other)
#   nuclear, hydro, wind, solar  the electricity they make (direct equivalent, rooftop PV included); hydrogen from
#   and geothermal               dedicated nuclear, wind or solar plants: the hydrogen made (shared by the resource
#                                inputs where a technology has two); solar and geothermal heat: the resource input of
#                                the heat technologies
#   w/ CCS                       the primary fuel of the technologies that capture CO2 (the rows of the package's
#                                carbon_seq_tech_map that go to Carbon Capture), traced through the delivery sectors
#                                they buy their fuel from
# The result carries the fuel labels of the package's primary energy map, and that map gives the variables.

rok_pe_primary_goods <- c(
  "regional oil" = "a oil", "regional natural gas" = "b natural gas", "regional coal" = "c coal",
  "regional biomass" = "d biomass", "regional woodpulp for energy" = "d biomass",
  "regional biomassOil" = "d biomassOil", "regional corn for ethanol" = "d corn for ethanol",
  "regional sugar for ethanol" = "d sugar for ethanol", "regional sugarbeet for ethanol" = "d sugar for ethanol",
  "traditional biomass" = "j traditional biomass",
  "waste fuel" = "waste fuel")          # the waste the inventory books as fossil fuel: a market of its own, no sector
rok_pe_electricity <- c(nuclear = "e nuclear", hydro = "f hydro", wind = "g wind", solar = "h solar", rooftop_pv = "h solar",
                        geothermal = "i geothermal")
rok_pe_heat <- c("global solar resource" = "global solar resource", "geothermal heat" = "geothermal")
rok_pe_dedicated <- c("nuclearFuelGenIII" = "e nuclear", "nuclearFuelGenII" = "e nuclear", "onshore wind resource" = "g wind",
                      "offshore wind resource" = "g wind", "global solar resource" = "h solar", "geothermal" = "i geothermal")
rok_pe_is_h2 <- function(sector) startsWith(sector, "H2") | startsWith(sector, "LH2")

# Hydrogen made from dedicated nuclear, wind or solar plants: scenario, year, fuel, value (the hydrogen output, as
# GCAM's own primary energy query counts it).
rok_pe_h2 <- function(it, h2, region) {
  none <- data.frame(scenario = character(0), year = numeric(0), fuel = character(0), value = numeric(0))
  r <- it[rok_pe_is_h2(it$sector) & it$input %in% names(rok_pe_dedicated), ]
  if (nrow(r) == 0 || is.null(h2)) return(none)
  key <- c("scenario", "year", "sector", "subsector", "technology")
  r$k <- do.call(paste, c(r[key], sep = "\r"))
  r$share <- r$value / ave(r$value, r$k, FUN = sum)
  o <- h2[h2$region == region & h2$Units == "EJ", ]
  o$k <- do.call(paste, c(o[key], sep = "\r"))
  out <- tapply(o$value, o$k, sum)
  v <- r$share * as.numeric(out[r$k])
  v[is.na(v)] <- 0
  data.frame(scenario = r$scenario, year = r$year, fuel = unname(rok_pe_dedicated[r$input]), value = v, stringsAsFactors = FALSE)
}
rok_pe_exports <- c("refined liquids export")

# Goods whose primary content is not a fuel of the technology that buys them (electricity, heat, hydrogen): a
# technology with capture that buys them does not use that primary energy itself.
rok_pe_not_fuel <- function(good) {
  grepl("^elect|^electricity|^H2|^LH2|hydrogen|district heat|industrial steam|heat$", good)
}

# Primary content per unit of each good, by fuel label, in one scenario and year: a primary good is one unit of its
# own label; another good holds what its sector's technologies buy per unit of what the region uses of it.
rok_pe_content <- function(it_sy) {
  use <- tapply(it_sy$value, it_sy$input, sum)
  memo <- list()
  content <- function(good, depth = 0) {
    if (!is.null(memo[[good]])) return(memo[[good]])
    res <- numeric(0)
    if (good %in% names(rok_pe_primary_goods)) {
      res <- stats::setNames(1, rok_pe_primary_goods[[good]])
    } else if (!rok_pe_not_fuel(good) && depth < 8 && good %in% it_sy$sector && isTRUE(use[good] > 0)) {
      own <- it_sy[it_sy$sector == good, ]
      for (j in seq_len(nrow(own))) {
        cj <- content(own$input[j], depth + 1)
        if (length(cj) > 0) {
          cj <- cj * own$value[j] / use[[good]]
          for (f in names(cj)) res[f] <- (if (is.na(res[f])) 0 else res[f]) + cj[[f]]
        }
      }
    }
    memo[[good]] <<- res
    res
  }
  content
}

# Primary fuel of the technologies that capture CO2: scenario, year, fuel, value.
rok_pe_ccs <- function(it, seq_tech, seq_map, region) {
  none <- data.frame(scenario = character(0), year = numeric(0), fuel = character(0), value = numeric(0))
  if (is.null(seq_tech) || nrow(seq_tech) == 0) return(none)
  cap <- unique(seq_map[!is.na(seq_map$var) & startsWith(seq_map$var, "Carbon Capture"), c("sector", "technology")])
  s <- seq_tech[seq_tech$region == region & seq_tech$value > 0, ]
  s <- unique(merge(s[, c("scenario", "sector", "technology", "year")], cap))
  if (nrow(s) == 0) return(none)
  out <- list()
  for (k in unique(paste(s$scenario, s$year, sep = "\r"))) {
    sc <- strsplit(k, "\r", fixed = TRUE)[[1]]
    it_sy <- it[it$scenario == sc[1] & it$year == as.numeric(sc[2]), ]
    content <- rok_pe_content(it_sy)
    techs <- s[s$scenario == sc[1] & s$year == as.numeric(sc[2]), ]
    buy <- merge(it_sy, techs[, c("sector", "technology")])
    tot <- numeric(0)
    for (j in seq_len(nrow(buy))) {
      cj <- content(buy$input[j]) * buy$value[j]
      for (f in names(cj)) tot[f] <- (if (is.na(tot[f])) 0 else tot[f]) + cj[[f]]
    }
    if (length(tot) > 0) out[[length(out) + 1]] <- data.frame(scenario = sc[1], year = as.numeric(sc[2]), fuel = names(tot),
                                                              value = as.numeric(tot), stringsAsFactors = FALSE)
  }
  if (length(out) == 0) none else do.call(rbind, out)
}

# Variables (scenario, var, year, value in EJ) of the region's primary energy.
rok_primary_energy <- function(inputs_tech, elec_gen, h2_tech, seq_tech, seq_map, pe_map, region) {
  it <- inputs_tech[inputs_tech$region == region & inputs_tech$Units == "EJ", ]
  keep <- c("scenario", "year", "fuel", "value")
  # A primary good is counted where it enters the region: the inputs of its own sector (domestic and imported supply),
  # as GCAM's primary energy query does; a good without a sector of its own (traditional biomass) where it is used.
  # The two differ only by the market's residual within the solver's tolerance (Korean regional oil 2050: 0.13%).
  own <- intersect(names(rok_pe_primary_goods), unique(it$sector))
  p <- rbind(transform(it[it$sector %in% own, ], good = sector),
             transform(it[it$input %in% setdiff(names(rok_pe_primary_goods), own), ], good = input))
  p$fuel <- unname(rok_pe_primary_goods[p$good])
  x <- it[it$sector %in% rok_pe_exports, ]
  x$fuel <- rep("a oil", nrow(x)); x$value <- -x$value
  h <- it[it$input %in% names(rok_pe_heat) & !(it$sector == "electricity" | startsWith(it$sector, "elec") | rok_pe_is_h2(it$sector)), ]
  h$fuel <- unname(rok_pe_heat[h$input])
  e <- elec_gen[elec_gen$region == region & elec_gen$Units == "EJ" & elec_gen$subsector %in% names(rok_pe_electricity), ]
  e$fuel <- unname(rok_pe_electricity[e$subsector])
  all <- rbind(p[, keep], x[, keep], h[, keep], e[, keep], rok_pe_h2(it, h2_tech, region)[, keep])
  tot <- stats::aggregate(value ~ scenario + year + fuel, data = all, FUN = sum)
  ccs <- rok_pe_ccs(it, seq_tech, seq_map, region)
  if (nrow(ccs) > 0) {
    m <- merge(tot, stats::setNames(ccs, c("scenario", "year", "fuel", "ccs")), all.x = TRUE)
    m$ccs[is.na(m$ccs)] <- 0
    m$ccs <- pmin(m$ccs, m$value)
    labels <- rbind(data.frame(scenario = m$scenario, year = m$year, fuel = m$fuel, value = m$value - m$ccs),
                    data.frame(scenario = m$scenario, year = m$year, fuel = paste(m$fuel, "CCS"), value = m$ccs))
    labels <- labels[labels$value != 0 | !endsWith(labels$fuel, " CCS"), ]
  } else {
    labels <- tot
  }
  mp <- pe_map
  if (!"var" %in% names(mp)) {
    vc <- grep("^var[0-9]+$", names(mp), value = TRUE)
    mp <- do.call(rbind, lapply(vc, function(v) data.frame(fuel = mp$fuel, var = mp[[v]], unit_conv = mp$unit_conv, stringsAsFactors = FALSE)))
  }
  mp <- mp[!is.na(mp$var) & mp$var != "" & mp$var != "NoReported", c("fuel", "var", "unit_conv")]
  miss <- setdiff(unique(labels$fuel), mp$fuel)
  if (length(miss) > 0) stop("fuel labels without a row in the primary energy map: ", paste(miss, collapse = ", "), call. = FALSE)
  v <- merge(labels, mp)
  v$value <- v$value * as.numeric(v$unit_conv)
  stats::aggregate(value ~ scenario + var + year, data = v, FUN = sum)
}
