################################################################################
# Checksum of a report: every total against the sum of its parts
#
#   other = total - sum(parts)
#
# Parts are the children of a variable in the report (one level down). A variable can be split in more than one way
# (Final Energy by carrier and by sector), so kaist/core/data/checksum_groups.csv puts the children in groups and each
# group is checked on its own. An aggregate among the children (Fossil = Coal + Gas + Oil) is checked against its
# members and left out of the group sum. The Kyoto gases are also checked gas by gas at every node:
#   Emissions|Kyoto Gases|X = Emissions|CO2|X + GWP_CH4 x Emissions|CH4|X + GWP_N2O x Emissions|N2O|X
#                             (+ Emissions|F-Gases at the top)
# What other is: for every check whose other exceeds the tolerance, the keys of the mapping tables that count in the
# total and in no part (other > 0), in more than one part, or in a part but not in the total (other < 0).
#
# Usage: called at the end of kaist/core/step1_generate_report.R, or on its own (any report of the package):
#   KAIST_CONFIG=<settings file> Rscript kaist/core/checksum.R [<report .xlsx or .csv>] [<output prefix>]
#   (defaults: {output_dir}/{run_name}.xlsx and {output_dir}/{run_name})
# Outputs: {prefix}_checksum.csv (one row per check, scenario, region and year with |other| above the tolerance)
#          {prefix}_checksum_summary.csv (one row per check: status, largest other, what other is)
# Settings (optional): checksum_tol_abs (1e-6), checksum_tol_rel (1e-6), checksum_gwp (c(CH4 = 28, N2O = 265)).
################################################################################

suppressMessages({
  library(dplyr)
  library(tidyr)
})

cs_read_report <- function(path) {
  d <- if (grepl("\\.xlsx$", path)) readxl::read_excel(path) else utils::read.csv(path, check.names = FALSE, stringsAsFactors = FALSE)
  d <- as.data.frame(d, stringsAsFactors = FALSE)
  names(d) <- as.character(names(d))
  d
}

cs_long <- function(report) {
  yrs <- grep("^[0-9]{4}$", names(report), value = TRUE)
  report %>%
    dplyr::select(Scenario, Region, Variable, Unit, dplyr::all_of(yrs)) %>%
    tidyr::pivot_longer(dplyr::all_of(yrs), names_to = "year", values_to = "value") %>%
    dplyr::mutate(value = suppressWarnings(as.numeric(value)))
}

cs_read_rules <- function(path = file.path(getwd(), "kaist/core/data/checksum_groups.csv")) {
  r <- utils::read.csv(path, comment.char = "#", stringsAsFactors = FALSE, na.strings = "", colClasses = "character")
  r[is.na(r)] <- ""
  r[order(r$family == ""), ]
}

# Group of each child of one parent: the first rule whose family matches the parent and whose name is the child's.
cs_group_children <- function(parent, names, rules) {
  fam_ok <- rules$family == "" | vapply(rules$family, function(f) f != "" && grepl(f, parent, perl = TRUE), logical(1))
  out <- lapply(names, function(n) {
    hit <- which(fam_ok & (rules$name == n | rules$name == "*"))
    if (length(hit) == 0) return(data.frame(name = n, group = "parts", members = "", partial = "", stringsAsFactors = FALSE))
    rules[hit[1], c("name", "group", "members", "partial")] %>% dplyr::mutate(name = n)
  })
  do.call(rbind, out)
}

# Checks of a report: one row per (check, total, part) with the weight of the part.
cs_relations <- function(variables, rules) {
  vars <- unique(variables)
  has_bar <- grepl("|", vars, fixed = TRUE)
  par <- data.frame(child = vars[has_bar], parent = sub("\\|[^|]*$", "", vars[has_bar]), stringsAsFactors = FALSE)
  par <- par[par$parent %in% vars, ]
  par$name <- sub("^.*\\|", "", par$child)
  rel <- list(); meta <- list()
  for (p in unique(par$parent)) {
    ch <- par[par$parent == p, ]
    g <- cs_group_children(p, ch$name, rules)
    g$child <- ch$child
    g <- g[g$group != "none", ]
    if (nrow(g) == 0) next
    is_agg <- vapply(seq_len(nrow(g)), function(i) {
      m <- strsplit(g$members[i], ";", fixed = TRUE)[[1]]
      length(m) > 0 && any(m %in% g$name)
    }, logical(1))
    for (i in which(is_agg)) {
      m <- intersect(strsplit(g$members[i], ";", fixed = TRUE)[[1]], g$name)
      id <- paste0(g$child[i], " = ", paste(m, collapse = " + "))
      meta[[id]] <- data.frame(check = id, kind = "aggregate", total = g$child[i], group = "members", partial = "", stringsAsFactors = FALSE)
      rel[[id]] <- data.frame(check = id, part = paste(p, m, sep = "|"), weight = 1, stringsAsFactors = FALSE)
    }
    gp <- g[!is_agg, ]
    for (grp in unique(gp$group)) {
      x <- gp[gp$group == grp, ]
      id <- paste0(p, " [", grp, "]")
      meta[[id]] <- data.frame(check = id, kind = "tree", total = p, group = grp, partial = if (any(x$partial == "yes")) "yes" else "",
                               stringsAsFactors = FALSE)
      rel[[id]] <- data.frame(check = id, part = x$child, weight = 1, stringsAsFactors = FALSE)
    }
  }
  list(meta = do.call(rbind, meta), rel = do.call(rbind, rel))
}

# Kyoto gases against the gases at every node of the Kyoto tree.
cs_kyoto_relations <- function(variables, gwp = c(CH4 = 28, N2O = 265)) {
  k <- grep("^Emissions\\|Kyoto Gases(\\||$)", unique(variables), value = TRUE)
  meta <- list(); rel <- list()
  for (v in k) {
    s <- sub("^Emissions\\|Kyoto Gases", "", v)
    parts <- c(CO2 = paste0("Emissions|CO2", s), CH4 = paste0("Emissions|CH4", s), N2O = paste0("Emissions|N2O", s))
    w <- c(CO2 = 1, CH4 = unname(gwp["CH4"]), N2O = unname(gwp["N2O"]) / 1000)
    if (s == "") { parts <- c(parts, F = "Emissions|F-Gases"); w <- c(w, F = 1) }
    keep <- parts %in% variables
    if (!any(keep)) next
    id <- paste0(v, " [gases]")
    meta[[id]] <- data.frame(check = id, kind = "gases", total = v, group = "gases", partial = if (s == "") "" else "f-gases",
                             stringsAsFactors = FALSE)
    rel[[id]] <- data.frame(check = id, part = unname(parts[keep]), weight = unname(w[keep]), stringsAsFactors = FALSE)
  }
  list(meta = do.call(rbind, meta), rel = do.call(rbind, rel))
}

# Values of every check by scenario, region and year.
cs_values <- function(long, meta, rel, tol_abs = 1e-6, tol_rel = 1e-6) {
  v <- long %>% dplyr::select(Scenario, Region, Variable, Unit, year, value)
  tot <- meta %>% dplyr::select(check, total) %>%
    dplyr::inner_join(v, by = c("total" = "Variable"), relationship = "many-to-many") %>%
    dplyr::select(check, Scenario, Region, year, total_value = value, total_unit = Unit)
  prt <- rel %>% dplyr::inner_join(v, by = c("part" = "Variable"), relationship = "many-to-many") %>%
    dplyr::group_by(check, Scenario, Region, year) %>%
    dplyr::summarise(parts_value = sum(value * weight, na.rm = TRUE),
                     part_units = paste(sort(unique(Unit[weight == 1])), collapse = "; "), .groups = "drop")
  dplyr::full_join(tot, prt, by = c("check", "Scenario", "Region", "year")) %>%
    dplyr::mutate(total_value = dplyr::coalesce(total_value, 0), parts_value = dplyr::coalesce(parts_value, 0),
                  other = total_value - parts_value,
                  out = abs(other) > tol_abs + tol_rel * pmax(abs(total_value), abs(parts_value)))
}

# Long mapping tables (key -> var) of the package with the KAIST and project rows, for "what other is".
cs_maps <- function(version) {
  ns <- asNamespace("gcamreport")
  files <- list.files(file.path(getwd(), "data"), pattern = paste0("_map_", version, "\\.rda$"))
  nm <- unique(c(sub("\\.rda$", "", files),
                 if (exists(".kaist_data")) grep(paste0("_map_", version, "$"), ls(.kaist_data), value = TRUE)))
  out <- list()
  for (n in nm) {
    m <- if (exists(".kaist_data") && exists(n, envir = .kaist_data, inherits = FALSE)) get(n, envir = .kaist_data) else get0(n, envir = ns)
    if (is.null(m) && file.exists(file.path(getwd(), "data", paste0(n, ".rda")))) {
      e <- new.env(); load(file.path(getwd(), "data", paste0(n, ".rda")), envir = e); m <- get(n, envir = e)
    }
    if (is.null(m)) next
    m <- as.data.frame(m, stringsAsFactors = FALSE)
    if (!"var" %in% names(m)) next
    keys <- setdiff(names(m), c("var", "unit_conv", "GCAM output unit"))
    if (length(keys) == 0) next
    lab <- do.call(paste, c(lapply(keys, function(k) m[[k]]), sep = " / "))
    out[[sub(paste0("_", version, "$"), "", n)]] <- data.frame(key = lab, var = m$var, stringsAsFactors = FALSE)
  }
  out
}

cs_list <- function(x, n = 8) {
  x <- sort(unique(x))
  if (length(x) == 0) return("")
  paste0(paste(utils::head(x, n), collapse = ", "), if (length(x) > n) sprintf(" ... (%d in all)", length(x)) else "")
}

# What other is, from the mapping tables: keys in the total and in no part, in more than one part, in a part only.
cs_explain_tree <- function(total, parts, maps) {
  out <- character(0)
  for (mn in names(maps)) {
    m <- maps[[mn]]
    m <- m[m$var %in% c(total, parts), ]
    if (nrow(m) == 0) next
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

# Kyoto node against its gases: what each gas's own tables put at this node and the Kyoto table does not (and back).
cs_explain_gases <- function(total, maps) {
  s <- sub("^Emissions\\|Kyoto Gases", "", total)
  ky <- maps[["kyoto_sector_map"]]
  if (is.null(ky)) return("")
  ky <- ky[ky$var == total, ]
  ky_gas <- sub(" / .*$", "", ky$key)
  ky_sec <- vapply(strsplit(ky$key, " / ", fixed = TRUE), function(z) if (length(z) >= 3) z[3] else NA_character_, "")
  out <- character(0)
  src <- list(CO2 = c("co2_tech_map", "co2_resource_map"), CH4 = c("nonco2_emis_sector_map", "nonco2_emis_resource_map"),
              N2O = c("nonco2_emis_sector_map", "nonco2_emis_resource_map"))
  for (g in names(src)) {
    gv <- paste0("Emissions|", g, s)
    own <- character(0)
    for (mn in src[[g]]) {
      m <- maps[[mn]]
      if (is.null(m)) next
      m <- m[m$var == gv, ]
      if (mn == "co2_resource_map") own <- c(own, paste0("resource ", m$key))
      else if (mn == "co2_tech_map") own <- c(own, sub(" / .*$", "", m$key))
      else if (mn == "nonco2_emis_sector_map") own <- c(own, vapply(strsplit(m$key, " / ", fixed = TRUE), `[`, "", 1))
      else own <- c(own, paste0("resource ", vapply(strsplit(m$key, " / ", fixed = TRUE), `[`, "", 2)))
    }
    kys <- ky_sec[grepl(paste0("^", g), ky_gas)]
    a <- setdiff(unique(own), unique(kys))
    a <- a[!is.na(a) & !grepl("^(resource )?\\s*$", a) & !grepl("(^| )NA( |$)", a)]
    if (length(a)) out <- c(out, paste0(g, " at this node, not in the Kyoto table (by sector name): ", cs_list(a)))
  }
  paste(out, collapse = " | ")
}

# Kyoto tree check: the same split in the gas rows (CO2, CH4, N2O) at the region and year of the largest other, and each
# node against its own gases. Computed from the report, so it also covers parts that the package adds in code.
cs_explain_kyoto_tree <- function(total, parts, region, year, long, gwp) {
  v <- long[long$Region == region & long$year == year, c("Variable", "value")]
  val <- function(x) { z <- v$value[v$Variable == x]; if (length(z)) sum(z, na.rm = TRUE) else NA_real_ }
  w <- c(CO2 = 1, CH4 = unname(gwp["CH4"]), N2O = unname(gwp["N2O"]) / 1000)
  sfx <- function(x) sub("^Emissions\\|Kyoto Gases", "", x)
  txt <- character(0)
  for (g in names(w)) {
    tg <- val(paste0("Emissions|", g, sfx(total)))
    if (is.na(tg)) next
    pg <- vapply(parts, function(p) val(paste0("Emissions|", g, sfx(p))), 0)
    d <- (tg - sum(pg, na.rm = TRUE)) * w[[g]]
    if (abs(d) > 1e-6 * max(abs(tg * w[[g]]), 1)) txt <- c(txt, sprintf("%s %.4g", g, d))
  }
  node <- function(x) {
    k <- val(x); if (is.na(k)) return(NA_real_)
    gs <- vapply(names(w), function(g) { z <- val(paste0("Emissions|", g, sfx(x))); if (is.na(z)) 0 else z * w[[g]] }, 0)
    k - sum(gs)
  }
  nd <- vapply(c(total, parts), node, 0)
  nd <- nd[!is.na(nd) & abs(nd) > 1e-6 * max(abs(val(total)), 1)]
  out <- c(if (length(txt)) paste0("gas rows split the same way leave (CO2-eq, ", region, " ", year, "): ", paste(txt, collapse = ", ")),
           if (length(nd)) paste0("Kyoto node minus its CO2, CH4 and N2O: ", paste(sprintf("%s %.4g", sub("^$", "total", sub("^Emissions\\|Kyoto Gases\\|?", "", names(nd))), nd), collapse = ", ")))
  paste(out, collapse = "; ")
}

cs_summary <- function(vals, meta, rel, maps = NULL, long = NULL, gwp = c(CH4 = 28, N2O = 265)) {
  units <- vals %>% dplyr::group_by(check) %>%
    dplyr::summarise(total_unit = paste(sort(unique(stats::na.omit(total_unit))), collapse = "; "),
                     part_units = paste(sort(unique(unlist(strsplit(stats::na.omit(part_units), "; ")))), collapse = "; "),
                     .groups = "drop")
  big <- vals %>% dplyr::group_by(check) %>%
    dplyr::summarise(cells = dplyr::n(), cells_out = sum(out),
                     max_other = other[which.max(abs(other))], at = paste(Region[which.max(abs(other))], year[which.max(abs(other))]),
                     total_there = total_value[which.max(abs(other))],
                     max_rel = suppressWarnings(max(abs(other[out]) / pmax(abs(total_value[out]), 1e-12))),
                     positive = any(out & other > 0), negative = any(out & other < 0),
                     regions_out = dplyr::n_distinct(Region[out]), .groups = "drop")
  s <- meta %>% dplyr::left_join(big, by = "check") %>% dplyr::left_join(units, by = "check") %>%
    dplyr::left_join(rel %>% dplyr::group_by(check) %>%
                       dplyr::summarise(parts = paste(ifelse(grepl("\\[gases\\]$", check), sub("^Emissions\\|([^|]+).*$", "\\1", part),
                                                             sub("^.*\\|", "", part)), collapse = "; "), .groups = "drop"), by = "check")
  s$max_rel[!is.finite(s$max_rel)] <- NA
  n_parts <- table(rel$check)
  s$n_parts <- as.integer(n_parts[s$check])
  # one part with other > 0: most likely the rest is not reported as a variable of its own
  s$partial[s$kind == "tree" & s$partial == "" & s$n_parts == 1 & !s$negative %in% TRUE] <- "one part"
  s$status <- dplyr::case_when(
    s$kind != "gases" & s$part_units != "" & s$total_unit != "" & s$part_units != s$total_unit ~ "units differ",
    is.na(s$cells_out) | s$cells_out == 0 ~ "ok",
    s$positive & s$negative ~ "other, both signs",
    s$positive ~ "other > 0",
    TRUE ~ "other < 0")
  s$what_other_is <- ""
  if (!is.null(maps)) {
    i <- which(!s$status %in% c("ok", "units differ"))
    for (j in i) {
      p <- rel$part[rel$check == s$check[j]]
      s$what_other_is[j] <- if (s$kind[j] == "gases") cs_explain_gases(s$total[j], maps) else cs_explain_tree(s$total[j], p, maps)
      if (s$kind[j] == "tree" && grepl("^Emissions\\|Kyoto Gases", s$total[j]) && !is.null(long)) {
        at <- strsplit(s$at[j], " (?=[0-9]{4}$)", perl = TRUE)[[1]]
        k <- cs_explain_kyoto_tree(s$total[j], p, at[1], at[2], long, gwp)
        if (nzchar(k)) s$what_other_is[j] <- paste(k, s$what_other_is[j], sep = " | mapping tables: ")
      }
    }
  }
  s %>% dplyr::arrange(factor(status, levels = c("other, both signs", "other < 0", "other > 0", "units differ", "ok")),
                       partial != "", dplyr::desc(abs(max_other)))
}

# Checksum of one report file; writes {prefix}_checksum.csv and {prefix}_checksum_summary.csv and returns the summary.
run_checksum <- function(report_path, prefix, version = NULL,
                         rules_path = file.path(getwd(), "kaist/core/data/checksum_groups.csv")) {
  tol_abs <- get0("checksum_tol_abs", ifnotfound = 1e-6)
  tol_rel <- get0("checksum_tol_rel", ifnotfound = 1e-6)
  gwp <- get0("checksum_gwp", ifnotfound = c(CH4 = 28, N2O = 265))
  long <- cs_long(cs_read_report(report_path))
  rules <- cs_read_rules(rules_path)
  tr <- cs_relations(long$Variable, rules)
  ky <- cs_kyoto_relations(long$Variable, gwp)
  meta <- rbind(tr$meta, ky$meta); rel <- rbind(tr$rel, ky$rel)
  vals <- cs_values(long, meta, rel, tol_abs, tol_rel)
  maps <- if (!is.null(version)) tryCatch(cs_maps(version), error = function(e) NULL) else NULL
  s <- cs_summary(vals, meta, rel, maps, long, gwp)
  utils::write.csv(vals %>% dplyr::filter(out) %>% dplyr::select(-out) %>% dplyr::arrange(check, Scenario, Region, year),
                   paste0(prefix, "_checksum.csv"), row.names = FALSE)
  utils::write.csv(s, paste0(prefix, "_checksum_summary.csv"), row.names = FALSE)
  tab <- table(factor(s$status, levels = c("ok", "other > 0", "other < 0", "other, both signs", "units differ")))
  cat(sprintf("\n=== Checksum: %d checks (%d total-vs-parts, %d aggregates, %d Kyoto against gases) ===\n",
              nrow(s), sum(s$kind == "tree"), sum(s$kind == "aggregate"), sum(s$kind == "gases")))
  cat(paste(sprintf("  %-18s %d", names(tab), as.integer(tab)), collapse = "\n"), "\n")
  top <- s %>% dplyr::filter(!status %in% c("ok", "units differ"), partial == "" | negative %in% TRUE) %>%
    dplyr::arrange(dplyr::desc(abs(max_other))) %>% utils::head(10)
  if (nrow(top)) {
    cat("  Largest other (complete groups; partial ones only when the parts exceed the total):\n")
    cat(paste(sprintf("    %-70s %12.4g  (%s)", substr(top$check, 1, 70), top$max_other, top$at), collapse = "\n"), "\n")
  }
  cat("  Reports:", paste0(prefix, "_checksum_summary.csv"), "(+ _checksum.csv)\n")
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
