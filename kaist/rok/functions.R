################################################################################
# GCAM-ROK data overrides (GCAM 9.1), applied in memory after kaist_overrides by
# the step1 project hook (patch_project_data).
#
# GCAM-ROK has sectors, technologies and inputs that neither GCAM 9.1 nor
# gcam-kaist9 has (industrial steam, autoproducer electricity, district heat
# production, the crude-only refinery good, the high-value chemical routes,
# clinker, carbon carrier inputs, bilateral coal and oil trade, ...). The
# package joins every query strictly to its maps, so each name needs a row
# before step1 runs. The rows are kept as a table, kaist/rok/data/rok_map_rows.csv:
# one line per name, either "reported like <an existing key>" or with its
# variables. kaist/rok/tools/list_mapping_gaps.R lists every missing name of a
# project in one pass.
#
# South Korea's CO2 variables are not taken from these rows: they are rebuilt
# by inventory category in kaist/rok/modules/inventory_co2.R (step2_inventory.R).
################################################################################

rok_map_rows_file <- file.path(getwd(), "kaist/rok/data/rok_map_rows.csv")

# Queries of the package that need a change on a GCAM-ROK database.
# - ag import vs. domestic supply: the query takes every input in Mt of the sectors named "regional ...". In GCAM-ROK
#   `regional natural gas` has nested subsectors (bilateral LNG) and an input in Mt (the carbon carrier
#   `gas carbon adjustment`), so its rows have one column more than the others and ModelInterface stops
#   (ArrayIndexOutOfBounds); rgcam then returns an empty query and the report cannot be built. Needed for databases
#   built before the carriers were labelled GtC (run r25a and earlier); without effect on later ones.
rok_query_fixes <- list(
  list(title = "ag import vs. domestic supply (Regional Armington competition)",
       from  = "contains(@name, 'regional'))",
       to    = "(contains(@name, 'regional') and not(@name='regional natural gas')))"),
  # The chemical routes and the cracker furnaces consume final energy (feedstock and fuel) but carry no final-energy
  # keyword in the model.
  list(title = "final energy consumption by sector and fuel",
       from  = "(exists(child::keyword/@final-energy)))]",
       to    = "(exists(child::keyword/@final-energy)) or @name='HVC olefins' or @name='HVC aromatics' or @name='cracker furnace')]"),
  # Primary energy is traced back from the inputs of the final-energy sectors, so the feedstock of the chemical routes
  # (naphtha, LPG, ethane, coal) was left out: the routes become starting sectors too. Their purchases of chemical
  # energy use and of furnace heat are traced from those sectors themselves; their refinery co-products are secondary
  # outputs whose crude the query already gives to refined liquids. These inputs are not traced from the routes.
  list(title = "primary energy consumption with CCS by region (direct equivalent)",
       from  = "(@name='unconventional oil production' or exists(child::keyword/@final-energy))]",
       to    = "(@name='unconventional oil production' or exists(child::keyword/@final-energy) or @name='HVC olefins' or @name='HVC aromatics')]"),
  list(title = "primary energy consumption with CCS by region (direct equivalent)",
       from  = "'unconventional oil', 'oil-credits', 'scrap'",
       to    = "'unconventional oil', 'oil-credits', 'chemical energy use', 'cracker furnace', 'olefin co-products', 'aromatic co-products', 'scrap'"),
  # Electricity made outside the electricity sector: industrial cogeneration (the query names "industrial energy use",
  # which GCAM 9.1 no longer has), CHP of district heat and industrial steam plants, steelworks and refinery power;
  # on-site power goes to elect_td_ind. The power-only plants of industry are a sector of their own
  # (autoproducer electricity), whose output carries the sector's name.
  list(title = "elec gen by gen tech",
       from  = "(@name='electricity' or @name='elect_td_bld' or @name='industrial energy use')]",
       to    = paste0("(@name='electricity' or @name='elect_td_bld' or @name='industrial energy use' or @name='other industrial energy use' or ",
                      "@name='process heat food processing' or @name='process heat paper' or @name='waste biomass for paper' or ",
                      "@name='district heat production' or @name='industrial steam production' or @name='iron and steel' or ",
                      "@name='refining' or @name='refining fossil' or @name='autoproducer electricity')]")),
  list(title = "elec gen by gen tech",
       from  = "*[@type='output' and (@name='electricity' or @name='elect_td_bld')]",
       to    = "*[@type='output' and (@name='electricity' or @name='elect_td_bld' or @name='elect_td_ind' or @name='autoproducer electricity')]"),
  # Since R33 the gas, oil and biomass plants of district heat CHP give their heat as a secondary output named
  # "district heat production"; capacity additions read every output name of the plants as a technology.
  list(title = "elec gen by gen tech and cooling tech and vintage",
       from  = "*[@type='output']/physical-output/node()",
       to    = "*[@type='output' and not(@name='district heat production')]/physical-output/node()"),
  # Production of high-value chemicals is the output of the routes (sectors HVC olefins and HVC aromatics, Mt). The
  # package renames every sector with "chemical" in its name to "chemical" and reports that output (EJ of chemical
  # energy use and feedstocks) as high-value chemicals.
  list(title = "industry primary output by sector",
       from  = "(@name='industry' or (exists(child::keyword[@final-energy='industry'])))]",
       to    = paste0("(((@name='industry' or (exists(child::keyword[@final-energy='industry']))) and ",
                      "not(@name='chemical energy use' or @name='chemical feedstocks')) or @name='HVC olefins' or @name='HVC aromatics')]"))
)

# A variable and its parents: "A|B|C|D" -> A|B, A|B|C, A|B|C|D, plus
# "A|B|Energy and Industrial Processes" when C is Energy or Industrial Processes.
rok_var_parents <- function(v) {
  p <- strsplit(v, "|", fixed = TRUE)[[1]]
  out <- vapply(2:length(p), function(i) paste(p[1:i], collapse = "|"), "")
  if (length(p) >= 3 && p[3] %in% c("Energy", "Industrial Processes"))
    out <- c(out, paste(p[1], p[2], "Energy and Industrial Processes", sep = "|"))
  unique(out)
}

# Rows for one map object from its lines of the table.
rok_build_map_rows <- function(obj, spec, map_name) {
  split_key <- function(x) { v <- strsplit(x, ";", fixed = TRUE)[[1]]; v[v == "NA"] <- NA; v }
  usual <- function(x) { t <- table(x, useNA = "no"); if (length(t) == 0) NA else names(t)[which.max(t)] }
  out <- vector("list", nrow(spec))
  for (i in seq_len(nrow(spec))) {
    kn <- strsplit(spec$keys[i], ";", fixed = TRUE)[[1]]
    kv <- split_key(spec$key[i])
    if (length(kn) != length(kv) || !all(kn %in% names(obj)))
      stop(sprintf("rok_map_rows.csv, %s, key '%s': columns '%s' do not fit the map", map_name, spec$key[i], spec$keys[i]), call. = FALSE)
    if (nzchar(spec$like[i])) {
      lv <- split_key(spec$like[i])
      sel <- rep(TRUE, nrow(obj))
      for (j in seq_along(kn)) {
        col <- as.character(obj[[kn[j]]])
        sel <- sel & (if (is.na(lv[j])) is.na(col) else (!is.na(col) & col == lv[j]))
      }
      rows <- obj[sel, , drop = FALSE]
      if (nrow(rows) == 0)
        stop(sprintf("rok_map_rows.csv, %s: the key to copy from, '%s', is not in the map", map_name, spec$like[i]), call. = FALSE)
    } else {
      vars <- strsplit(spec$var[i], ";", fixed = TRUE)[[1]]
      if (length(vars) == 0) stop(sprintf("rok_map_rows.csv, %s, key '%s': neither like nor var", map_name, spec$key[i]), call. = FALSE)
      if (identical(tolower(spec$chain[i]), "yes")) vars <- unique(unlist(lapply(vars, rok_var_parents)))
      rows <- obj[rep(1, length(vars)), , drop = FALSE]
      for (cn in setdiff(names(obj), c(kn, "var"))) {
        val <- if (cn == "unit_conv" && nzchar(spec$unit_conv[i])) spec$unit_conv[i] else usual(obj[[cn]])
        rows[[cn]] <- methods::as(val, class(obj[[cn]])[1])
      }
      rows$var <- vars
    }
    for (j in seq_along(kn)) rows[[kn[j]]] <- methods::as(kv[j], class(obj[[kn[j]]])[1])
    out[[i]] <- rows
  }
  dplyr::bind_rows(out)
}

# patch_project_data -----------------------------------------------------------
# Called by the step1 project hook after patch_gcam_data(version) and before
# inject_kaist_data(). An object already patched by kaist_overrides is taken
# from .kaist_data, otherwise it is loaded from data/. Idempotent: rows with a
# key of the table are replaced.
patch_project_data <- function(version) {
  if (version != "v9.1") {
    warning(sprintf("patch_project_data: the GCAM-ROK rows are written for v9.1, not '%s' -- nothing applied.", version))
    return(invisible(FALSE))
  }
  spec <- utils::read.csv(rok_map_rows_file, comment.char = "#", colClasses = "character",
                          na.strings = character(0), check.names = FALSE, encoding = "UTF-8")
  need <- c("map", "keys", "key", "like", "var", "chain", "unit_conv", "note")
  if (!identical(names(spec), need)) stop("rok_map_rows.csv: the columns must be ", paste(need, collapse = ", "), call. = FALSE)
  bad <- which(!nzchar(spec$map) | !nzchar(spec$keys) | !nzchar(spec$key) | (nzchar(spec$like) == nzchar(spec$var)))
  if (length(bad) > 0)
    stop("rok_map_rows.csv: line(s) without map, keys or key, or with both or neither of like and var (a comma inside a field?): ",
         paste(utils::head(spec$key[bad], 5), collapse = " | "), call. = FALSE)
  get_obj <- function(short) {
    nm <- paste0(short, "_", version)
    if (exists(nm, envir = .kaist_data, inherits = FALSE)) return(get(nm, envir = .kaist_data))
    f <- gcam_rda_path(nm)
    if (!file.exists(f)) stop("patch_project_data: no data object '", nm, "' (map named in rok_map_rows.csv)", call. = FALSE)
    e <- new.env(); load(f, envir = e); e[[nm]]
  }
  n <- 0
  for (short in unique(spec$map)) {
    obj <- get_obj(short)
    s <- spec[spec$map == short, , drop = FALSE]
    new <- rok_build_map_rows(obj, s, short)
    key <- unique(unlist(strsplit(s$keys, ";", fixed = TRUE)))
    assign(paste0(short, "_", version), .bind_kaist_rows(obj, new, key), envir = .kaist_data)
    n <- n + nrow(s)
  }
  queries <- get_obj("queries_general")
  for (fx in rok_query_fixes) {
    i <- which(vapply(queries, function(q) identical(q$title, fx$title), logical(1)))
    if (length(i) != 1) stop("patch_project_data: query '", fx$title, "' not found in queries_general_", version, call. = FALSE)
    if (grepl(fx$to, queries[[i]]$query, fixed = TRUE)) next
    if (!grepl(fx$from, queries[[i]]$query, fixed = TRUE))
      stop("patch_project_data: the text to change is not in query '", fx$title, "'", call. = FALSE)
    queries[[i]]$query <- sub(fx$from, fx$to, queries[[i]]$query, fixed = TRUE)
  }
  assign(paste0("queries_general_", version), queries, envir = .kaist_data)
  message(sprintf("patch_project_data(%s, GCAM-ROK): %d names in %d map(s): %s; %d query fix(es)",
                  version, n, length(unique(spec$map)), paste(unique(spec$map), collapse = ", "), length(rok_query_fixes)))
  invisible(TRUE)
}


################################################################################
# The inventory step
################################################################################
# Functions of the modules (data in, data out); sourcing defines them only.
for (f in c("inventory_co2.R", "inventory_gases.R", "inventory_workbook.R", "primary_energy.R")) source(file.path(getwd(), "kaist/rok/modules", f))

# Rebuild one region's emission rows of a wide report by inventory category (kaist/rok/README.md): CO2, CH4 and N2O
# from the project, the Kyoto gas rows as the sum of the gases at each node, and for the other regions the two
# sources the package leaves out of the Kyoto rows. Needs the loaded package with the overrides applied.
# Settings (optional): rok_gwp_version ("AR5"), rok_gwp_extra (c(NF3 = 16.1), Mt CO2-eq per kt).
# Returns a list: report, variables (every model year, the units of the report), changes, fgas, notes.
rok_inventory_step <- function(report, prj, region = target_region, version = paste0("v", version_number), lulucf = TRUE) {
  ns <- asNamespace("gcamreport")
  g <- function(name) as.data.frame(get(paste0(name, "_", version), envir = ns), stringsAsFactors = FALSE)
  q <- function(name) as.data.frame(rgcam::getQuery(prj, name), stringsAsFactors = FALSE)
  template_vars <- unique(g("template")[["Variable"]])
  tables <- rok_read_tables(file.path(getwd(), "kaist/rok/data"))
  notes <- character(0); note <- function(...) notes <<- c(notes, sprintf(...))

  co2_tech <- q("CO2 emissions by tech (excluding resource production)")
  co2_res <- q("CO2 emissions by resource production")
  vars <- rok_co2_variables(co2_tech, q("CO2 emissions by sector (no bio) (excluding resource production)"), co2_res,
                            q("inputs by tech"), q("CO2 sequestration by tech"), stock_map = g("co2_tech_map"), tables = tables, region = region)
  um <- attr(vars, "unmapped")
  if (!is.null(um)) {
    print(unique(um[, c("sector", "subsector", "technology")]), row.names = FALSE)
    stop("technologies without a row in the package's map or in kaist/rok/data/rok_co2_map.csv", call. = FALSE)
  }
  nonco2_sub <- q("nonCO2 emissions by subsector (excluding resource production)")
  nc <- rok_nonco2_variables(nonco2_sub, q("nonCO2 emissions by resource production"), g("nonco2_emis_sector_map"), g("nonco2_emis_resource_map"),
                             rules = tables$nonco2_rules, template_vars = template_vars, region = region)
  ch4 <- nc[nc$var == "Emissions|CH4" | startsWith(nc$var, "Emissions|CH4|"), ]
  n2o <- nc[nc$var == "Emissions|N2O" | startsWith(nc$var, "Emissions|N2O|"), ]

  gw <- as.data.frame(get(paste0("ghg_GWP_", get0("rok_gwp_version", ifnotfound = "AR5")), envir = ns), stringsAsFactors = FALSE)
  gw <- gw[is.na(gw$sector), ]
  gwp_ch4 <- gw$GWP[gw$GHG_gases == "CH4"]; gwp_n2o <- gw$GWP[gw$GHG_gases == "N2O"]
  extra_gwp <- get0("rok_gwp_extra", ifnotfound = c(NF3 = 16.1))
  fgases <- !gw$GHG_gases %in% c("CH4", "N2O", "CO2")
  gwp_f <- rbind(data.frame(gas = gw$GHG_gases[fgases], GWP = gw$GWP[fgases]), data.frame(gas = names(extra_gwp), GWP = as.numeric(extra_gwp)))
  extra_q <- intersect("NF3 emissions by subsector", rgcam::listQueries(prj))
  extra <- if (length(extra_q) > 0) do.call(rbind, lapply(extra_q, q)) else NULL
  if (is.null(extra)) note("No NF3 query in the project (settings: project_queries): NF3 is not counted.")
  fg <- rok_fgas(nonco2_sub, extra, gwp_f, tables$fgas_nodes, region)

  kyoto <- rok_kyoto_variables(vars, ch4, n2o, fg$kyoto, gwp_ch4, gwp_n2o)
  variables <- rbind(vars[, c("scenario", "var", "year", "value")], nc[, c("scenario", "var", "year", "value")], fg$totals, fg$sum_co2e, kyoto)

  before <- report
  changes <- list()
  keep <- function(r, what) {
    ch <- attr(r, "changes"); if (!is.null(ch)) changes[[what]] <<- ch
    sk <- attr(r, "skipped")
    if (length(sk) > 0) note("Variables of the module that the template does not have (not written): %s", paste(sk, collapse = "; "))
    r
  }
  report <- keep(rok_replace_co2(report, vars, region, template_vars), "CO2")
  report <- keep(rok_replace_gas(report, ch4, region, "Emissions|CH4", "Mt CH4/yr", template_vars), "CH4")
  report <- keep(rok_replace_gas(report, n2o, region, "Emissions|N2O", "kt N2O/yr", template_vars), "N2O")
  report <- keep(rok_replace_gas(report, fg$sum_co2e, region, "Emissions|F-Gases", "Mt CO2-equiv/yr", template_vars), "F-Gases")
  land <- rok_afolu_land(report, region, template_vars)
  if (!is.null(land)) report <- keep(rok_replace_gas(report, land, region, "Emissions|CO2|AFOLU|Land", "Mt CO2/yr", template_vars), "Land")
  report <- keep(rok_rebuild_kyoto(report, fg$kyoto, region, template_vars, gwp_ch4, gwp_n2o), "Kyoto")
  # Primary energy from what the region consumes (modules/primary_energy.R), not traced back from final energy
  pe <- rok_primary_energy(q("inputs by tech"), q("elec gen by subsector"), q("hydrogen production by tech"), q("CO2 sequestration by tech"),
                           g("carbon_seq_tech_map"), g("primary_energy_map"), region)
  report <- keep(rok_replace_gas(report, pe, region, "Primary Energy", "EJ/yr", template_vars), "Primary Energy")
  variables <- rbind(variables, pe[, c("scenario", "var", "year", "value")])
  report <- rok_kyoto_add_left_out(report, co2_res, nonco2_sub, g("nonco2_emis_sector_map"), gwp_ch4, gwp_n2o, skip = region, template_vars = template_vars)
  added <- attr(report, "added")

  # The totals of the gases must not move: the same emissions, booked by category. The Kyoto total gains what the
  # package leaves out: the CO2 of resource production, the CH4 and N2O of agricultural waste burning, and the gases
  # it does not have (NF3).
  yrs <- rok_year_cols(report)
  row_of <- function(d, v) { r <- d[d$Region == region & d$Variable == v, yrs, drop = FALSE]; if (nrow(r) == 0) rep(0, length(yrs)) else colSums(r) }
  by_year <- function(d, f = 1) {
    x <- stats::setNames(rep(0, length(yrs)), yrs); d <- d[as.character(d$year) %in% yrs, ]
    if (nrow(d) > 0) { t <- tapply(d$value * f, as.character(d$year), sum); x[names(t)] <- t }
    x
  }
  lul_reg <- 0
  # Land use by the inventory's coverage: the model's land-use change and the adjustment gas (KAIST LULUCF). In the
  # KMIP pipeline module b9 adds the adjustment (lulucf = FALSE here) and project_step2_korea moves it into Land.
  have <- rgcam::listQueries(prj)
  lul <- if ("LUC emissions by region" %in% have)
    rok_lulucf(q("LUC emissions by region"), if ("LULUCF inventory adjustment by region" %in% have) q("LULUCF inventory adjustment by region") else NULL, region)
  if (!is.null(lul)) {
    variables <- rbind(variables, data.frame(scenario = lul$scenario, var = "Emissions|CO2|AFOLU|Land", year = lul$year, value = lul$luc + lul$adjustment,
                                             stringsAsFactors = FALSE))
    if (lulucf && any(lul$adjustment != 0)) {
      report <- rok_lulucf_into_land(rok_lulucf_adjust(report, lul, region), region, template_vars)
      lul_reg <- by_year(data.frame(year = lul$year, value = lul$adjustment))
      note("Land use of %s by the inventory's coverage: adjustment of %.2f Mt CO2 in %s added to the land-use rows", region,
           lul$adjustment[lul$year == 2021][1], "2021")
    }
  }
  res_reg <- by_year(co2_res[co2_res$region == region, ], 44 / 12)
  left_out <- fg$by_node[fg$by_node$family %in% names(extra_gwp), ]
  extra_reg <- by_year(data.frame(year = left_out$year, value = left_out$co2e))
  awb <- nonco2_sub[nonco2_sub$region == region & nonco2_sub$ghg %in% c("CH4_AWB", "N2O_AWB"), ]
  awb_reg <- by_year(data.frame(year = awb$year, value = awb$value * ifelse(awb$ghg == "CH4_AWB", gwp_ch4, gwp_n2o)))
  moved <- c(CO2 = max(abs(row_of(report, "Emissions|CO2") - row_of(before, "Emissions|CO2") - lul_reg)),
             CH4 = max(abs(row_of(report, "Emissions|CH4") - row_of(before, "Emissions|CH4"))),
             N2O = max(abs(row_of(report, "Emissions|N2O") - row_of(before, "Emissions|N2O"))),
             Kyoto = max(abs(row_of(report, "Emissions|Kyoto Gases") - row_of(before, "Emissions|Kyoto Gases") - res_reg - awb_reg - extra_reg - lul_reg)))
  note("Totals of %s: largest change %.4f Mt CO2, %.6f Mt CH4, %.6f kt N2O", region, moved[["CO2"]], moved[["CH4"]], moved[["N2O"]])
  note("Kyoto total of %s: + CO2 of resource production (%.3f Mt at most) + agricultural waste burning (%.3f) + %s (%.2f), otherwise %.4f Mt",
       region, max(res_reg), max(awb_reg), paste(names(extra_gwp), collapse = ", "), max(extra_reg), moved[["Kyoto"]])
  if (moved[["CO2"]] > 0.05 || moved[["Kyoto"]] > 0.5) warning("a total moved more than expected: a source is reported in one path and not in the other")
  ym <- if ("2021" %in% yrs) "2021" else yrs[1]
  if (max(added$resource + added$burning) > 0)
    note("Other regions together, added to their Kyoto rows in %s: CO2 of resource production %.1f Mt, agricultural waste burning %.1f Mt CO2-eq",
         ym, added$resource[[ym]], added$burning[[ym]])
  gap <- function(parent, children) max(abs(row_of(report, parent) - Reduce(`+`, lapply(children, function(v) row_of(report, v)))))
  note("Parents minus their parts: CO2 energy and industrial processes %.6f; Kyoto gases %.6f",
       gap("Emissions|CO2|Energy and Industrial Processes", c("Emissions|CO2|Energy", "Emissions|CO2|Industrial Processes")),
       gap("Emissions|Kyoto Gases", paste0("Emissions|Kyoto Gases|", c("Energy", "Industrial Processes", "Product Use", "AFOLU", "Waste", "Other"))))
  ch <- do.call(rbind, changes)
  ch <- ch[abs(ch$new - ch$old) > 1e-9, ]
  note("Rows changed or added for %s: %s", region,
       paste(sprintf("%s %d", names(changes), vapply(changes, function(x) length(unique(x$variable[abs(x$new - x$old) > 1e-9])), integer(1))), collapse = ", "))
  list(report = report, variables = variables, changes = ch, fgas = fg, tables = tables, notes = notes)
}

################################################################################
# KMIP pipeline (kaist/kmip step2 to step5) on a GCAM-ROK report
################################################################################
# Hooks of kaist/kmip/step2_adjust.R. The inventory step runs on the report of all regions before the Korea modules;
# a6 and b6 are left out (settings: step2_skip): the chemical routes are in Mt, and the model carries 2.C.1 itself.

project_step2 <- function(data, prj) {
  r <- rok_inventory_step(as.data.frame(data, stringsAsFactors = FALSE, check.names = FALSE), prj, lulucf = FALSE)
  cat(paste0("  [GCAM-ROK] ", r$notes), sep = "\n")
  tibble::as_tibble(rok_kmip_primary_basis(r$report, target_region))
}

# Module a3 (kaist/kmip/modules/a3_nuclear_renewables.R) multiplies the nuclear and renewable primary energy of every
# region and of World before this hook, and the inventory step then rebuilds the region's primary energy on the direct
# equivalent. The rebuilt rows get module a3's factor again, and World the same change, so the region is on the
# pipeline's basis like the other regions.
rok_kmip_primary_basis <- function(report, region, world = "World") {
  yrs <- rok_year_cols(report)
  pe <- which(report$Region == region & (report$Variable == "Primary Energy" | startsWith(report$Variable, "Primary Energy|")))
  if (length(pe) == 0) return(report)
  old <- report[pe, , drop = FALSE]
  new <- scale_renewable_primary(old)
  report[pe, yrs] <- new[, yrs]
  for (i in seq_along(pe)) {
    w <- which(report$Region == world & report$Scenario == old$Scenario[i] & report$Variable == old$Variable[i])
    if (length(w) == 1) report[w, yrs] <- as.list(as.numeric(report[w, yrs]) + as.numeric(new[i, yrs]) - as.numeric(old[i, yrs]))
  }
  cat(sprintf("  [GCAM-ROK] Primary energy of %s on module a3's basis: nuclear and renewables x %s\n", region,
              formals(scale_renewable_primary)$factor))
  report
}

# After module b9 has added the LULUCF inventory adjustment: the adjustment belongs to the land rows too. The KMIP
# mapping reads steel process emissions from the row that module b6 makes; here it is the model's own process carbon
# (inventory 2.C.1).
project_step2_korea <- function(data_korea, prj) {
  tv <- unique(as.data.frame(get(paste0("template_v", version_number), envir = asNamespace("gcamreport")))[["Variable"]])
  data_korea <- tibble::as_tibble(rok_lulucf_into_land(as.data.frame(data_korea, stringsAsFactors = FALSE, check.names = FALSE), target_region, tv))
  src <- "Emissions|CO2|Industrial Processes|Iron and Steel"; dst <- "Emissions|GHGs|Non-Energy|Industrial Process|Iron and Steel"
  r <- data_korea[data_korea$Variable == src, , drop = FALSE]
  if (nrow(r) == 0 || any(data_korea$Variable == dst)) return(data_korea)
  r$Variable <- dst
  cat("  [GCAM-ROK] ", dst, " = ", src, "\n", sep = "")
  rbind(data_korea, r)
}

# Rows of the step2 report that the inventory step changes (step4 checkpoint B; shape of check_exceptions).
project_check_exceptions <- tibble::tribble(
  ~pattern,                                                      ~scope,  ~type,      ~module, ~verify, ~note,
  "^Emissions\\|(CO2|CH4|N2O|Kyoto Gases)(\\||$)",                "all",   "replaced", "rok",   "none",  "rebuilt by inventory category (kaist/rok)",
  "^Emissions\\|F-Gases$",                                        "all",   "replaced", "rok",   "none",  "sum of the F-gases with NF3 (kaist/rok)",
  "^Emissions\\|(CO2|Kyoto Gases)\\|AFOLU\\|Land(\\|Land Use and Land-Use Change)?$", "korea", "scaled", "rok", "none", "+ CO2_LULUCF_adj, after b9",
  "^Primary Energy\\|(Biomass|Coal|Gas|Oil|Fossil|Non-Biomass Renewables)(\\||$)", "all", "replaced", "rok", "none",
  "rebuilt from what the region consumes (kaist/rok/modules/primary_energy.R); nuclear, renewables and the total are a3's rows"
)
