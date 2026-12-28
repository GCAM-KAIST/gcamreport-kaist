################################################################################
# Checksum of a report: every total against the sum of its parts
#
#   other = total - sum(parts)
#
# Which variables are the parts of a total:
#   1. the `components` column of the template, where the IAMC definition names the parts (group "definition");
#   2. otherwise the children one level down. A variable can be split in more than one way (Final Energy by carrier
#      and by sector), so kaist/core/data/checksum_groups.csv puts the children in groups and each group is checked
#      on its own. An aggregate among the children (Fossil = Coal + Gas + Oil) is checked against its members and
#      left out of the group sum. A child in another unit than its parent (a share in %, an HFC species) is no part;
#   3. the Kyoto gases against the gases at every node:
#      Emissions|Kyoto Gases|X = Emissions|CO2|X + GWP_CH4 x Emissions|CH4|X + GWP_N2O x Emissions|N2O|X
#                                (+ Emissions|F-Gases at the top, and Emissions|F-Gases|X where the caller supplies it)
#      The template has F-gases only as a total; a project that books F-gases by node can pass them as extra rows
#      (run_checksum(extra = )), which count in this check only and are not written to the report.
#      with the package's GWPs for GWP_version. The gas rows must be in a mass of their own gas (Mt, kt or Gt).
# What other is: for every check whose other exceeds the tolerance, the keys of the mapping tables that count in the
# total and in no part (other > 0), in more than one part, or in a part but not in the total (other < 0).
#
# Usage: called at the end of kaist/core/step1_generate_report.R, or on its own (any report of the package):
#   KAIST_CONFIG=<settings file> Rscript kaist/core/checksum.R [<report .xlsx or .csv>] [<output prefix>]
#   (defaults: {output_dir}/{run_name}.xlsx and {output_dir}/{run_name})
# Outputs: {prefix}_checksum_summary.csv (one row per check: status, largest other, what other is)
#          {prefix}_checksum.csv (one row per check, model, scenario, region and year that is not in order)
#          {prefix}_checksum_groups.csv (every parent and child with its group and where the group comes from; the
#                                        column flag marks the children to look at)
# Settings (optional): checksum_tol_abs (1e-6), checksum_tol_rel (1e-6), GWP_version ("AR5"; step1 makes the report
#   with the same setting), checksum_gwp (c(CH4 = , N2O = ) in place of the package's values).
################################################################################

suppressMessages({
  library(dplyr)
  library(tidyr)
})

########## Reading ##########

# Every column as text; cs_long turns the year columns into numbers. (A column whose type is guessed from its first
# rows can come back as logical.)
cs_read_report <- function(path) {
  d <- if (grepl("\\.xlsx$", path)) {
    readxl::read_excel(path, col_types = "text")
  } else {
    utils::read.csv(path, check.names = FALSE, stringsAsFactors = FALSE, colClasses = "character")
  }
  d <- as.data.frame(d, stringsAsFactors = FALSE)
  names(d) <- as.character(names(d))
  d
}

cs_long <- function(report) {
  report <- as.data.frame(report, stringsAsFactors = FALSE)
  miss <- setdiff(c("Scenario", "Region", "Variable", "Unit"), names(report))
  if (length(miss) > 0) stop("checksum: the report has no column ", paste(miss, collapse = ", "), call. = FALSE)
  if (!"Model" %in% names(report)) report$Model <- ""
  report$Model[is.na(report$Model)] <- ""
  dup <- duplicated(report[, c("Model", "Scenario", "Region", "Variable")])
  if (any(dup)) {
    stop("checksum: ", sum(dup), " row(s) repeat a Model, Scenario, Region and Variable (for example ",
         paste(utils::head(unique(report$Variable[dup]), 3), collapse = "; "), "); a repeated row would count twice",
         call. = FALSE)
  }
  yrs <- grep("^[0-9]{4}$", names(report), value = TRUE)
  report[yrs] <- lapply(report[yrs], function(x) suppressWarnings(as.numeric(x)))
  report %>%
    dplyr::select(Model, Scenario, Region, Variable, Unit, dplyr::all_of(yrs)) %>%
    tidyr::pivot_longer(dplyr::all_of(yrs), names_to = "year", values_to = "value")
}

# A table of the package: with the KAIST and project rows when step1 has loaded them, else the package's own.
cs_package_data <- function(name) {
  if (exists(".kaist_data") && exists(name, envir = .kaist_data, inherits = FALSE)) return(get(name, envir = .kaist_data))
  if ("gcamreport" %in% loadedNamespaces()) {
    x <- get0(name, envir = asNamespace("gcamreport"))
    if (!is.null(x)) return(x)
  }
  f <- file.path(getwd(), "data", paste0(name, ".rda"))
  if (!file.exists(f)) return(NULL)
  e <- new.env()
  load(f, envir = e)
  get(name, envir = e)
}

########## Groups of children ##########

# Families of sibling names. A name that is a carrier under one parent and a source under another (Other,
# Electricity, Hydrogen, Solar) takes its group from its siblings: a rule with `when` applies only when two or more
# names of that family are among the other children.
cs_families <- list(carriers = c("Gases", "Liquids", "Solids", "Heat"),
                    sources = c("Biomass", "Coal", "Gas", "Oil", "Fossil", "Nuclear", "Wind", "Hydro"))

cs_read_rules <- function(path = file.path(getwd(), "kaist/core/data/checksum_groups.csv")) {
  raw <- readLines(path, warn = FALSE)
  keep <- which(!grepl("^#", raw) & nzchar(trimws(raw)))
  r <- utils::read.csv(text = raw[keep], stringsAsFactors = FALSE, na.strings = "", colClasses = "character")
  r[is.na(r)] <- ""
  r$line <- keep[-1]
  bad <- setdiff(unique(r$when), c("", names(cs_families)))
  if (length(bad) > 0) stop("checksum_groups.csv: unknown value of `when`: ", paste(bad, collapse = ", "), call. = FALSE)
  bad <- setdiff(unique(r$partial), c("", "yes", "alone"))
  if (length(bad) > 0) stop("checksum_groups.csv: unknown value of `partial`: ", paste(bad, collapse = ", "), call. = FALSE)
  r
}

# Rows of the rules that fit each child of one parent, in the order of the file (the first one wins).
cs_rule_hits <- function(parent, names, rules) {
  fam_ok <- rules$family == "" | vapply(rules$family, function(f) f != "" && grepl(f, parent, perl = TRUE), logical(1))
  lapply(names, function(n) {
    shows <- vapply(cs_families, function(f) sum(setdiff(names, n) %in% f) >= 2, logical(1))
    when_ok <- rules$when == ""
    when_ok[!when_ok] <- shows[rules$when[!when_ok]]
    which(fam_ok & when_ok & (rules$name == n | rules$name == "*"))
  })
}

cs_group_children <- function(parent, names, rules) {
  hits <- cs_rule_hits(parent, names, rules)
  out <- lapply(seq_along(names), function(i) {
    if (length(hits[[i]]) == 0) {
      return(data.frame(name = names[i], group = "parts", members = "", partial = "", line = NA_integer_, stringsAsFactors = FALSE))
    }
    r <- rules[hits[[i]][1], c("name", "group", "members", "partial", "line")]
    r$name <- names[i]
    r
  })
  do.call(rbind, out)
}

# The template's `components`: the variables that the IAMC definition says add up to a total. Returns total, part and
# whether the part is in the report, for the totals of the report.
cs_read_definitions <- function(version, vars) {
  if (is.null(version)) return(NULL)
  path <- file.path(getwd(), "inst/extdata/template", sub("^v", "GCAM", version), "common-definitions-template.csv")
  if (!file.exists(path)) return(NULL)
  first <- which(!grepl("^#", readLines(path, n = 50, warn = FALSE)))[1]
  t <- utils::read.csv(path, skip = first - 1, check.names = FALSE, stringsAsFactors = FALSE, colClasses = "character")
  if (!all(c("variable", "components") %in% names(t))) return(NULL)
  d <- t[!is.na(t$components) & nzchar(trimws(t$components)), c("variable", "components")]
  out <- list()
  for (i in seq_len(nrow(d))) {
    x <- trimws(d$components[i])
    if (grepl("[{}]", x)) next                       # named lists of components are not read
    p <- trimws(strsplit(gsub("^\\[|\\]$", "", x), ",", fixed = TRUE)[[1]])
    p <- gsub("^['\"]|['\"]$", "", p[nzchar(p)])
    if (length(p) == 0 || !all(p %in% t$variable)) next
    out[[length(out) + 1]] <- data.frame(total = d$variable[i], part = p, stringsAsFactors = FALSE)
  }
  d <- do.call(rbind, out)
  if (is.null(d)) return(NULL)
  d <- d[d$total %in% vars, , drop = FALSE]
  d$present <- d$part %in% vars
  d
}

# Checks of a report: one row per check (meta), one row per check and part with the weight of the part (rel), and
# the group of every child (audit). units: data frame Variable, Unit of the report.
cs_relations <- function(units, rules, defs = NULL) {
  vars <- unique(units$Variable)
  unit_of <- stats::setNames(units$Unit[match(vars, units$Variable)], vars)
  rel <- list(); meta <- list(); audit <- list()
  add <- function(id, kind, total, group, partial, parts, absent = "") {
    meta[[id]] <<- data.frame(check = id, kind = kind, total = total, group = group, partial = partial, absent = absent,
                              units_ok = TRUE, stringsAsFactors = FALSE)
    rel[[id]] <<- data.frame(check = id, part = parts, weight = 1, stringsAsFactors = FALSE)
  }

  def_totals <- character(0)
  if (!is.null(defs) && nrow(defs) > 0) {
    for (t in unique(defs$total)) {
      d <- defs[defs$total == t, ]
      if (!any(d$present)) next
      def_totals <- c(def_totals, t)
      add(paste0(t, " [definition]"), "definition", t, "definition", "", d$part[d$present],
          paste(sub("^.*\\|", "", d$part[!d$present]), collapse = "; "))
    }
  }

  has_bar <- grepl("|", vars, fixed = TRUE)
  par <- data.frame(child = vars[has_bar], parent = sub("\\|[^|]*$", "", vars[has_bar]), stringsAsFactors = FALSE)
  par <- par[par$parent %in% vars, ]
  par$name <- sub("^.*\\|", "", par$child)
  for (p in unique(par$parent)) {
    ch <- par[par$parent == p, ]
    g <- cs_group_children(p, ch$name, rules)
    g$child <- ch$child
    g$source <- ifelse(is.na(g$line), "no rule", paste("rule, line", g$line))
    g$flag <- ""
    # children that the parent's definition names are checked there
    in_def <- if (p %in% def_totals) g$child %in% defs$part[defs$total == p] else rep(FALSE, nrow(g))
    g$group[in_def] <- "definition"
    g$source[in_def] <- "definition"
    # a child in another unit than its parent is not a part of it
    cu <- unname(unit_of[g$child])
    off <- !in_def & g$group != "none" & !is.na(unit_of[[p]]) & !is.na(cu) & cu != unit_of[[p]]
    g$flag[off] <- "unit"
    live <- !in_def & !off & g$group != "none"
    is_agg <- vapply(seq_len(nrow(g)), function(i) {
      m <- strsplit(g$members[i], ";", fixed = TRUE)[[1]]
      live[i] && length(m) > 0 && any(m %in% g$name[!off])
    }, logical(1))
    # "@siblings": the group of the other children, when they share one
    for (i in which(live & g$group == "@siblings")) {
      o <- live & !is_agg & g$partial != "yes" & g$group != "@siblings"
      grp <- unique(g$group[o])
      if (length(grp) == 1) {
        g$group[i] <- grp
        g$source[i] <- paste0(g$source[i], " (as its siblings)")
      } else if (length(grp) == 0) {
        g$group[i] <- "parts"
      } else {
        g$group[i] <- "none"
        g$flag[i] <- "group not clear"
        live[i] <- FALSE
      }
    }
    # a child alone in its group next to a group of two or more is in the wrong group, unless its rule expects it
    n_in <- table(g$group[live & !is_agg])
    lone <- live & !is_agg & g$partial == "" & g$group %in% names(n_in)[n_in == 1] & any(n_in >= 2)
    g$flag[lone] <- "alone in its group"
    audit[[p]] <- data.frame(parent = p, child = g$child, group = g$group, source = g$source, flag = g$flag,
                             parent_unit = unname(unit_of[[p]]), child_unit = cu, stringsAsFactors = FALSE)

    for (i in which(is_agg)) {
      if (g$child[i] %in% def_totals) next
      m <- intersect(strsplit(g$members[i], ";", fixed = TRUE)[[1]], g$name[!off])
      add(paste0(g$child[i], " = ", paste(m, collapse = " + ")), "aggregate", g$child[i], "members", "", paste(p, m, sep = "|"))
    }
    gp <- which(live & !is_agg)
    for (grp in unique(g$group[gp])) {
      x <- gp[g$group[gp] == grp]
      partial <- if (any(g$partial[x] == "yes")) "yes" else if (length(x) == 1 && g$partial[x] == "alone") "one part" else ""
      add(paste0(p, " [", grp, "]"), "tree", p, grp, partial, g$child[x])
    }
  }
  list(meta = do.call(rbind, meta), rel = do.call(rbind, rel), audit = do.call(rbind, audit))
}

########## Kyoto gases against the gases ##########

# CH4 and N2O per tonne in CO2-equivalents, from the package's table of the report's GWP version. Agricultural
# sources have a value of their own (AR6 gives them another one for CH4).
cs_gwp <- function(gwp_version = "AR5", override = NULL) {
  out <- list(CH4 = c(other = 28, agr = 28), N2O = c(other = 265, agr = 265), source = "AR5")
  t <- cs_package_data(paste0("ghg_GWP_", gwp_version))
  if (!is.null(t)) {
    t <- as.data.frame(t, stringsAsFactors = FALSE)
    for (g in c("CH4", "N2O")) {
      o <- t$GWP[t$GHG_gases == g & is.na(t$sector)]
      a <- t$GWP[t$GHG_gases == g & t$sector %in% "AGR"]
      if (length(o) > 0) out[[g]] <- c(other = o[1], agr = if (length(a) > 0) a[1] else o[1])
    }
    out$source <- gwp_version
  } else if (gwp_version != "AR5") {
    warning("checksum: no table ghg_GWP_", gwp_version, "; AR5 values are used", call. = FALSE)
  }
  if (!is.null(override)) {
    for (g in intersect(names(override), c("CH4", "N2O"))) out[[g]] <- c(other = override[[g]], agr = override[[g]])
    out$source <- "checksum_gwp"
  }
  out
}

# Factor to Mt of an emission row whose unit names a mass and the species ("kt N2O/yr" for N2O gives 0.001). NA when
# the unit is no mass per year or names another species: a CH4 or N2O row that is already in CO2-equivalents (as
# after step3) must not be weighted again. species "CO2e": CO2-equivalents (the Kyoto rows and the F-gases).
cs_mt <- function(unit, species) {
  if (is.na(unit)) return(NA_real_)
  u <- sub("/yr$", "", trimws(unit))
  m <- regmatches(u, regexec("^(Mt|kt|Gt) +(.+)$", u))[[1]]
  if (length(m) == 0) return(NA_real_)
  what <- if (grepl("^CO2[- ]?(e|eq|equiv|equivalent)$", m[3], ignore.case = TRUE)) "CO2e" else m[3]
  if (what != species && !(species == "CO2e" && what == "CO2")) return(NA_real_)
  c(Mt = 1, kt = 1e-3, Gt = 1e3)[[m[2]]]
}

cs_agr_node <- "|AFOLU|Agriculture"

# Weight of every gas row of one Kyoto node, to Mt of CO2-equivalents. Nodes at or below agriculture take the
# agricultural values; the nodes above it hold both kinds, so the agricultural part gets the difference on top.
cs_kyoto_parts <- function(s, vars, unit_of, gwp) {
  parts <- character(0); w <- numeric(0)
  add <- function(var, weight, species) {
    if (!var %in% vars) return(FALSE)
    parts <<- c(parts, var)
    w <<- c(w, weight * cs_mt(unit_of[[var]], species))
    TRUE
  }
  below <- startsWith(s, cs_agr_node)
  above <- s %in% c("", "|AFOLU", "|AFOLU [NGHGI]")
  add(paste0("Emissions|CO2", s), 1, "CO2")
  for (g in c("CH4", "N2O")) {
    there <- add(paste0("Emissions|", g, s), if (below) gwp[[g]][["agr"]] else gwp[[g]][["other"]], g)
    if (there && above && gwp[[g]][["agr"]] != gwp[[g]][["other"]]) {
      add(paste0("Emissions|", g, cs_agr_node), gwp[[g]][["agr"]] - gwp[[g]][["other"]], g)
    }
  }
  add(paste0("Emissions|F-Gases", s), 1, "CO2e")   # at the top the report's total; at a node only when supplied
  data.frame(part = parts, weight = w, stringsAsFactors = FALSE)
}

cs_kyoto_relations <- function(units, gwp = cs_gwp()) {
  vars <- unique(units$Variable)
  unit_of <- stats::setNames(units$Unit[match(vars, units$Variable)], vars)
  meta <- list(); rel <- list()
  for (v in grep("^Emissions\\|Kyoto Gases(\\||$)", vars, value = TRUE)) {
    s <- sub("^Emissions\\|Kyoto Gases", "", v)
    x <- cs_kyoto_parts(s, vars, unit_of, gwp)
    if (nrow(x) == 0) next
    ft <- cs_mt(unit_of[[v]], "CO2e")
    id <- paste0(v, " [gases]")
    meta[[id]] <- data.frame(check = id, kind = "gases", total = v, group = "gases", partial = if (s == "" || paste0("Emissions|F-Gases", s) %in% vars) "" else "f-gases",
                             absent = "", units_ok = !is.na(ft) && !any(is.na(x$weight)), stringsAsFactors = FALSE)
    rel[[id]] <- data.frame(check = id, part = x$part, weight = x$weight / ft, stringsAsFactors = FALSE)
  }
  list(meta = do.call(rbind, meta), rel = do.call(rbind, rel))
}

########## Values ##########

# Every check by model, scenario, region and year. cell: checked (other = total - parts), total missing (parts
# without a total), parts missing (a total and none of its parts), units differ. Cells with neither are left out.
cs_values <- function(long, meta, rel, tol_abs = 1e-6, tol_rel = 1e-6) {
  v <- long %>% dplyr::select(Model, Scenario, Region, Variable, Unit, year, value)
  tot <- meta %>% dplyr::select(check, total) %>%
    dplyr::inner_join(v, by = c("total" = "Variable"), relationship = "many-to-many") %>%
    dplyr::select(check, Model, Scenario, Region, year, total_value = value, total_unit = Unit)
  prt <- rel %>% dplyr::inner_join(v, by = c("part" = "Variable"), relationship = "many-to-many") %>%
    dplyr::group_by(check, Model, Scenario, Region, year) %>%
    dplyr::summarise(parts_value = sum(value * weight, na.rm = TRUE), parts_there = sum(!is.na(value)),
                     part_units = paste(sort(unique(Unit[weight == 1])), collapse = "; "), .groups = "drop")
  bad_units <- meta$check[!meta$units_ok]
  dplyr::full_join(tot, prt, by = c("check", "Model", "Scenario", "Region", "year")) %>%
    dplyr::mutate(parts_there = dplyr::coalesce(parts_there, 0L), parts_value = dplyr::coalesce(parts_value, 0),
                  cell = dplyr::case_when(check %in% bad_units ~ "units differ",
                                          is.na(total_value) & abs(parts_value) <= tol_abs ~ "empty",
                                          is.na(total_value) ~ "total missing",
                                          parts_there == 0 & abs(total_value) > tol_abs ~ "parts missing",
                                          TRUE ~ "checked"),
                  other = dplyr::if_else(cell == "checked", total_value - parts_value, NA_real_),
                  out = cell == "checked" & abs(other) > tol_abs + tol_rel * pmax(abs(total_value), abs(parts_value))) %>%
    dplyr::filter(cell != "empty")
}

########## What other is ##########

# Long mapping tables (key columns, key, var) of the package with the KAIST and project rows.
cs_maps <- function(version) {
  tail <- paste0("_map_", version)
  files <- sub("\\.rda$", "", list.files(file.path(getwd(), "data"), pattern = "\\.rda$"))
  nm <- unique(c(files[endsWith(files, tail)],
                 if (exists(".kaist_data")) { x <- ls(.kaist_data); x[endsWith(x, tail)] }))
  out <- list()
  for (n in nm) {
    m <- cs_package_data(n)
    if (is.null(m)) next
    m <- as.data.frame(m, stringsAsFactors = FALSE)
    if (!"var" %in% names(m)) next
    keys <- setdiff(names(m), c("var", "unit_conv", "GCAM output unit"))
    if (length(keys) == 0) next
    m$key <- do.call(paste, c(lapply(keys, function(k) m[[k]]), sep = " / "))
    out[[substr(n, 1, nchar(n) - nchar(version) - 1)]] <- m[, c("key", "var", keys)]
  }
  out
}

cs_list <- function(x, n = 8) {
  x <- sort(unique(x))
  if (length(x) == 0) return("")
  paste0(paste(utils::head(x, n), collapse = ", "), if (length(x) > n) sprintf(" ... (%d in all)", length(x)) else "")
}

# From the mapping tables: keys in the total and in no part, in more than one part, in a part only.
cs_explain_tree <- function(total, parts, maps) {
  out <- character(0)
  for (mn in names(maps)) {
    m <- maps[[mn]]
    m <- m[m$var %in% c(total, parts), c("key", "var")]
    if (nrow(m) == 0) next
    if (!any(m$var == total)) {
      out <- c(out, paste0(mn, " - holds parts and not the total (the total comes from another table or from code)"))
      next
    }
    if (!any(m$var %in% parts)) {
      out <- c(out, paste0(mn, " - holds the total and none of the parts (they come from another table or from code)"))
      next
    }
    s <- m %>% dplyr::group_by(key) %>%
      dplyr::summarise(in_total = any(var == total), n_parts = dplyr::n_distinct(var[var %in% parts]), .groups = "drop")
    a <- s$key[s$in_total & s$n_parts == 0]; b <- s$key[s$n_parts >= 2]; c <- s$key[!s$in_total & s$n_parts >= 1]
    txt <- c(if (length(a)) paste0("in the total only: ", cs_list(a)),
             if (length(b)) paste0("in more than one part: ", cs_list(b)),
             if (length(c)) paste0("in a part only: ", cs_list(c)))
    if (length(txt)) out <- c(out, paste0(mn, " - ", paste(txt, collapse = "; ")))
  }
  if (length(out) == 0) "not in one mapping table: the total or the parts are computed in code" else paste(out, collapse = " | ")
}

# Kyoto node against its gases: the sectors and resources that a gas's own tables put at this node and the Kyoto
# table does not, and the other way round. Names are compared as they stand in the tables (sector or resource).
cs_explain_gases <- function(total, maps) {
  s <- sub("^Emissions\\|Kyoto Gases", "", total)
  ky <- maps[["kyoto_sector_map"]]
  if (is.null(ky)) return("")
  ky <- ky[ky$var == total, ]
  fam <- function(x) sub("_.*$", "", x)
  src <- list(CO2 = c("co2_tech_map", "co2_resource_map"), CH4 = c("nonco2_emis_sector_map", "nonco2_emis_resource_map"),
              N2O = c("nonco2_emis_sector_map", "nonco2_emis_resource_map"))
  out <- character(0)
  for (g in names(src)) {
    gv <- paste0("Emissions|", g, s)
    own <- character(0)
    for (mn in src[[g]]) {
      m <- maps[[mn]]
      if (is.null(m)) next
      m <- m[m$var == gv, ]
      if ("ghg" %in% names(m)) m <- m[fam(m$ghg) == g, ]
      own <- c(own, if ("resource" %in% names(m)) m$resource else m$sector)
    }
    kys <- ky$sector[fam(ky$ghg) == g]
    own <- unique(own[!is.na(own) & nzchar(own)]); kys <- unique(kys[!is.na(kys) & nzchar(kys)])
    a <- setdiff(own, kys); b <- setdiff(kys, own)
    if (length(a)) out <- c(out, paste0(g, " at this node, not in the Kyoto table: ", cs_list(a)))
    if (length(b)) out <- c(out, paste0(g, " in the Kyoto table, not at this node of the gas: ", cs_list(b)))
  }
  paste(out, collapse = " | ")
}

# Kyoto tree check: the same split in the gas rows (CO2, CH4, N2O) in the cell of the largest other, and each node
# against its own gases. Computed from the report, so it also covers what the package adds in code.
# at: one row with Model, Scenario, Region, year.
cs_explain_kyoto_tree <- function(total, parts, at, long, gwp) {
  v <- long[long$Model == at$Model & long$Scenario == at$Scenario & long$Region == at$Region & long$year == at$year,
            c("Variable", "Unit", "value")]
  vars <- v$Variable
  unit_of <- stats::setNames(v$Unit, vars)
  val <- stats::setNames(v$value, vars)
  sfx <- function(x) sub("^Emissions\\|Kyoto Gases", "", x)
  # nothing is read from gas rows whose units cannot be weighted
  for (x in c(total, parts)) if (anyNA(cs_kyoto_parts(sfx(x), vars, unit_of, gwp)$weight)) return("")
  # CO2-equivalents of each gas at a node (Mt)
  co2e <- function(x) {
    p <- cs_kyoto_parts(sfx(x), vars, unit_of, gwp)
    if (nrow(p) == 0) return(c(CO2 = NA_real_, CH4 = NA_real_, N2O = NA_real_))
    p$gas <- sub("^Emissions\\|([^|]+).*$", "\\1", p$part)
    p$x <- val[p$part] * p$weight
    vapply(c("CO2", "CH4", "N2O"), function(g) if (any(p$gas == g)) sum(p$x[p$gas == g], na.rm = TRUE) else NA_real_, 0)
  }
  kyoto <- function(x) if (x %in% vars) val[[x]] * cs_mt(unit_of[[x]], "CO2e") else NA_real_
  tg <- co2e(total)
  pg <- vapply(parts, co2e, c(CO2 = 0, CH4 = 0, N2O = 0))
  d <- tg - rowSums(pg, na.rm = TRUE)
  d <- d[!is.na(d) & abs(d) > 1e-6 * pmax(abs(tg), 1)]
  nd <- vapply(c(total, parts), function(x) kyoto(x) - sum(co2e(x), na.rm = TRUE), 0)
  nd <- nd[!is.na(nd) & abs(nd) > 1e-6 * max(abs(kyoto(total)), 1, na.rm = TRUE)]
  where <- paste(at$Region, at$year)
  out <- c(if (length(d)) paste0("gas rows split the same way leave (CO2-eq, ", where, "): ",
                                 paste(sprintf("%s %.4g", names(d), d), collapse = ", ")),
           if (length(nd)) paste0("Kyoto node minus its CO2, CH4 and N2O: ",
                                  paste(sprintf("%s %.4g", sub("^$", "total", sub("^Emissions\\|Kyoto Gases\\|?", "", names(nd))), nd),
                                        collapse = ", ")))
  paste(out, collapse = "; ")
}

########## Summary ##########

cs_imax <- function(x) if (all(is.na(x))) NA_integer_ else which.max(abs(x))

cs_status_levels <- c("other, both signs", "other < 0", "other > 0", "total missing", "parts missing", "units differ", "ok")

cs_summary <- function(vals, meta, rel, maps = NULL, long = NULL, gwp = cs_gwp()) {
  several <- dplyr::n_distinct(vals$Scenario) > 1 || dplyr::n_distinct(vals$Model) > 1
  units <- vals %>% dplyr::group_by(check) %>%
    dplyr::summarise(total_unit = paste(sort(unique(stats::na.omit(total_unit))), collapse = "; "),
                     part_units = paste(sort(unique(unlist(strsplit(stats::na.omit(part_units), "; ")))), collapse = "; "),
                     .groups = "drop")
  big <- vals %>% dplyr::group_by(check) %>%
    dplyr::summarise(cells = sum(cell == "checked"), cells_out = sum(out),
                     cells_total_missing = sum(cell == "total missing"), cells_parts_missing = sum(cell == "parts missing"),
                     i = cs_imax(other),
                     max_other = other[i], at_model = Model[i], at_scenario = Scenario[i], at_region = Region[i], at_year = year[i],
                     total_there = total_value[i],
                     max_rel = suppressWarnings(max(abs(other[out]) / pmax(abs(total_value[out]), 1e-12))),
                     positive = any(out & other > 0), negative = any(out & other < 0),
                     regions_out = dplyr::n_distinct(Region[out]), .groups = "drop") %>%
    dplyr::select(-i) %>%
    dplyr::mutate(at = dplyr::if_else(is.na(at_region), NA_character_,
                                      paste0(at_region, " ", at_year, if (several) paste0(", ", at_scenario) else "")))
  s <- meta %>% dplyr::left_join(big, by = "check") %>% dplyr::left_join(units, by = "check") %>%
    dplyr::left_join(rel %>% dplyr::group_by(check) %>%
                       dplyr::summarise(parts = paste(ifelse(grepl("\\[gases\\]$", check), sub("^Emissions\\|([^|]+).*$", "\\1", part),
                                                             sub("^.*\\|", "", part)), collapse = "; "),
                                        n_parts = dplyr::n(), .groups = "drop"), by = "check")
  s$max_rel[!is.finite(s$max_rel)] <- NA
  for (k in c("cells", "cells_out", "cells_total_missing", "cells_parts_missing")) s[[k]][is.na(s[[k]])] <- 0L
  for (k in c("total_unit", "part_units")) s[[k]][is.na(s[[k]])] <- ""
  # one part with other > 0: most likely the rest is not reported as a variable of its own
  s$partial[s$kind != "gases" & s$partial == "" & s$n_parts == 1 & !s$negative %in% TRUE] <- "one part"
  s$status <- dplyr::case_when(
    !s$units_ok ~ "units differ",
    s$kind != "gases" & s$part_units != "" & s$total_unit != "" & s$part_units != s$total_unit ~ "units differ",
    s$cells_out > 0 & s$positive & s$negative ~ "other, both signs",
    s$cells_out > 0 & s$positive ~ "other > 0",
    s$cells_out > 0 ~ "other < 0",
    s$cells_total_missing > 0 ~ "total missing",
    s$cells_parts_missing > 0 ~ "parts missing",
    TRUE ~ "ok")
  s$what_other_is <- ""
  for (j in which(grepl("^other", s$status))) {
    p <- rel$part[rel$check == s$check[j]]
    txt <- ""
    if (!is.null(maps)) txt <- if (s$kind[j] == "gases") cs_explain_gases(s$total[j], maps) else cs_explain_tree(s$total[j], p, maps)
    if (s$kind[j] != "gases" && grepl("^Emissions\\|Kyoto Gases", s$total[j]) && !is.null(long)) {
      at <- data.frame(Model = s$at_model[j], Scenario = s$at_scenario[j], Region = s$at_region[j], year = s$at_year[j],
                       stringsAsFactors = FALSE)
      k <- cs_explain_kyoto_tree(s$total[j], p, at, long, gwp)
      if (nzchar(k)) txt <- if (nzchar(txt)) paste(k, txt, sep = " | mapping tables: ") else k
    }
    if (nzchar(s$absent[j])) {
      a <- paste0("the definition also names ", s$absent[j], " (not in the report)")
      txt <- if (nzchar(txt)) paste(a, txt, sep = " | ") else a
    }
    s$what_other_is[j] <- txt
  }
  s %>%
    dplyr::select(check, kind, total, group, partial, status, cells, cells_out, cells_total_missing, cells_parts_missing,
                  max_other, at, total_there, max_rel, positive, negative, regions_out, total_unit, part_units, parts, n_parts,
                  absent, what_other_is, at_model, at_scenario, at_region, at_year) %>%
    dplyr::arrange(factor(status, levels = cs_status_levels), partial != "", dplyr::desc(abs(max_other)))
}

########## One report ##########

# Checksum of one report file; writes {prefix}_checksum.csv, {prefix}_checksum_summary.csv and
# {prefix}_checksum_groups.csv and returns the summary (NULL for a report without a total that has parts).
# extra (optional): rows in the long form of cs_long (Model, Scenario, Region, Variable, Unit, year, value) that the
# report does not hold, used by the Kyoto check only (F-gases by node, Emissions|F-Gases|X in Mt CO2-equiv/yr).
run_checksum <- function(report_path, prefix, version = NULL,
                         rules_path = file.path(getwd(), "kaist/core/data/checksum_groups.csv"), extra = NULL) {
  tol_abs <- get0("checksum_tol_abs", ifnotfound = 1e-6)
  tol_rel <- get0("checksum_tol_rel", ifnotfound = 1e-6)
  gwp <- cs_gwp(get0("GWP_version", ifnotfound = "AR5"), get0("checksum_gwp", ifnotfound = NULL))
  long <- cs_long(cs_read_report(report_path))
  units <- long %>% dplyr::distinct(Variable, Unit)
  tr <- cs_relations(units, cs_read_rules(rules_path), cs_read_definitions(version, unique(long$Variable)))
  extra_vars <- character(0)
  if (!is.null(extra) && nrow(extra) > 0) {
    extra <- as.data.frame(extra, stringsAsFactors = FALSE)
    extra$year <- as.character(extra$year); extra$value <- as.numeric(extra$value)
    extra <- extra[extra$year %in% unique(long$year), c("Model", "Scenario", "Region", "Variable", "Unit", "year", "value")]
    if (any(extra$Variable %in% units$Variable)) stop("checksum: extra rows repeat variables of the report", call. = FALSE)
    extra_vars <- unique(extra$Variable)
  }
  long_k <- if (length(extra_vars) > 0) dplyr::bind_rows(long, extra) else long
  ky <- cs_kyoto_relations(long_k %>% dplyr::distinct(Variable, Unit), gwp)
  # An extra row completes a Kyoto node only where every model, scenario and region with the node has it. Otherwise
  # the node stays partial (F-gases without a row, as without extra rows), and a node whose only part is an extra
  # row is not checked.
  if (length(extra_vars) > 0 && !is.null(ky$meta)) {
    key <- function(d) unique(paste(d$Model, d$Scenario, d$Region))
    drop <- character(0)
    for (id in ky$meta$check) {
      p <- ky$rel$part[ky$rel$check == id]; fv <- intersect(p, extra_vars)
      if (length(fv) == 0) next
      tot <- ky$meta$total[ky$meta$check == id]
      if (all(key(long[long$Variable == tot & !is.na(long$value), ]) %in% key(extra[extra$Variable %in% fv, ]))) next
      if (length(setdiff(p, fv)) == 0) drop <- c(drop, id) else ky$meta$partial[ky$meta$check == id] <- "f-gases"
    }
    ky$meta <- ky$meta[!ky$meta$check %in% drop, ]; ky$rel <- ky$rel[!ky$rel$check %in% drop, ]
  }
  long <- long_k
  meta <- rbind(tr$meta, ky$meta); rel <- rbind(tr$rel, ky$rel)
  if (is.null(meta) || nrow(meta) == 0) {
    cat("\n=== Checksum: no total with parts in this report ===\n")
    return(invisible(NULL))
  }
  if (!is.null(tr$audit)) utils::write.csv(tr$audit, paste0(prefix, "_checksum_groups.csv"), row.names = FALSE)
  vals <- cs_values(long, meta, rel, tol_abs, tol_rel)
  maps <- if (!is.null(version)) tryCatch(cs_maps(version), error = function(e) NULL) else NULL
  s <- cs_summary(vals, meta, rel, maps, long, gwp)
  utils::write.csv(vals %>% dplyr::filter(out | cell != "checked") %>% dplyr::select(-out, -parts_there) %>%
                     dplyr::arrange(check, Model, Scenario, Region, year),
                   paste0(prefix, "_checksum.csv"), row.names = FALSE)
  utils::write.csv(s, paste0(prefix, "_checksum_summary.csv"), row.names = FALSE)
  tab <- table(factor(s$status, levels = rev(cs_status_levels)))
  cat(sprintf("\n=== Checksum: %d checks (%d by definition, %d total-vs-parts, %d aggregates, %d Kyoto against gases; GWP %s) ===\n",
              nrow(s), sum(s$kind == "definition"), sum(s$kind == "tree"), sum(s$kind == "aggregate"), sum(s$kind == "gases"),
              gwp$source))
  cat(paste(sprintf("  %-18s %d", names(tab), as.integer(tab)), collapse = "\n"), "\n")
  top <- s %>% dplyr::filter(grepl("^other", status), partial == "" | negative %in% TRUE) %>%
    dplyr::arrange(dplyr::desc(abs(max_other))) %>% utils::head(10)
  if (nrow(top)) {
    cat("  Largest other (complete groups; partial ones only when the parts exceed the total):\n")
    cat(paste(sprintf("    %-70s %12.4g  (%s)", substr(top$check, 1, 70), top$max_other, top$at), collapse = "\n"), "\n")
  }
  n_unit <- sum(tr$audit$flag == "unit"); n_look <- sum(!tr$audit$flag %in% c("", "unit"))
  if (n_look > 0) cat(sprintf("  %d child variable(s) without a clear group: see the column flag of the groups file\n", n_look))
  if (n_unit > 0) cat(sprintf("  %d child variable(s) in another unit than their parent are left out of the sums\n", n_unit))
  cat("  Reports:", paste0(prefix, "_checksum_summary.csv"), "(+ _checksum.csv, _checksum_groups.csv)\n")
  invisible(s)
}

########## Run on its own ##########
if (sys.nframe() == 0L) {
  source(file.path(getwd(), "kaist/core/config.R"))
  args <- commandArgs(trailingOnly = TRUE)
  report_path <- if (length(args) >= 1) args[1] else file.path(output_dir, paste0(run_name, ".xlsx"))
  prefix <- if (length(args) >= 2) args[2] else sub("\\.(xlsx|csv)$", "", report_path)
  suppressMessages(devtools::load_all(".", reset = TRUE, quiet = TRUE))
  patch_gcam_data(paste0("v", version_number))
  if (exists("patch_project_data", mode = "function")) {
    patch_project_data(paste0("v", version_number))
    inject_kaist_data()
  }
  run_checksum(report_path, prefix, version = paste0("v", version_number))
}
