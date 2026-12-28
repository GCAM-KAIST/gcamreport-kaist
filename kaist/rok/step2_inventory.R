################################################################################
# GCAM-ROK step 2: South Korea's emission variables by inventory category
#
# PURPOSE:
#   The step1 report follows the package's maps: one technology, one variable.
#   The national inventory (GIR) books some technologies in two categories
#   (blast furnaces: fuel in 1.A.2.a, process carbon in 2.C.1), pooled
#   autoproducer plants with their owners, and every F-gas in sector 2. This
#   step rebuilds the region's CO2, CH4 and N2O rows from the project so that
#   each variable holds one inventory category (kaist/rok/README.md), rebuilds
#   its Kyoto gas rows as the sum of the gases at each node, and sets the result
#   beside the inventory.
#
# usage (repo root):
#   KAIST_CONFIG=kaist/rok/config/<run>.R Rscript kaist/rok/step2_inventory.R
#
# PREREQUISITES: kaist/core/step1_generate_report.R with the same settings file.
#
# OUTPUT (output_dir):
#   {run_name}_inventory.csv / .xlsx    the step1 report with the region's emission rows rebuilt
#   {run_name}_inventory_variables.csv  the variables of the modules, every model year from 1990
#   {run_name}_inventory_changes.csv    old and new value of every changed row
#   {run_name}_inventory_check.csv      gas, inventory group and year: inventory, report, difference, within the
#                                       tolerance or explained (data/inventory_explained.csv)
#   {run_name}_inventory_checksum*.csv  every total against the sum of its parts (kaist/core/checksum.R)
#                                       (needs the workbook: environment variable ROK_INVENTORY)
# SETTINGS (optional, in the settings file):
#   rok_gwp_version ("AR5"), rok_gwp_extra (c(NF3 = 16.1), Mt CO2-eq per kt, for gases the package does not have),
#   rok_check_tol_abs (c(CO2 = 0.5, GHG = 0.5, other = 0.05), Mt), rok_check_tol_rel (0.01)
################################################################################

source(file.path(getwd(), "kaist/core/config.R"))

prj_files <- list.files(output_dir, pattern = paste0("^", run_name, "_project_.*\\.dat$"), full.names = TRUE)
if (length(prj_files) == 0) stop("No project file found. Run kaist/core/step1_generate_report.R first.")
prj_file <- prj_files[order(file.mtime(prj_files), decreasing = TRUE)[1]]
cat("Using project file:", basename(prj_file), "\n")

devtools::load_all(".", reset = TRUE)
version <- paste0("v", version_number)
patch_gcam_data(version)
if (exists("patch_project_data", mode = "function")) {
  patch_project_data(version)
  inject_kaist_data()
}
suppressMessages({library(dplyr); library(rgcam)})

report <- as.data.frame(readxl::read_excel(file.path(output_dir, paste0(run_name, ".xlsx"))), stringsAsFactors = FALSE, check.names = FALSE)
prj <- rgcam::loadProject(prj_file)

res <- rok_inventory_step(report, prj)
cat(res$notes, sep = "\n")

v <- res$variables
utils::write.csv(v[order(v$scenario, v$var, v$year), ], file.path(output_dir, paste0(run_name, "_inventory_variables.csv")), row.names = FALSE)
utils::write.csv(res$changes, file.path(output_dir, paste0(run_name, "_inventory_changes.csv")), row.names = FALSE)
utils::write.csv(res$report, file.path(output_dir, paste0(run_name, "_inventory.csv")), row.names = FALSE)
writexl::write_xlsx(res$report, file.path(output_dir, paste0(run_name, "_inventory.xlsx")))

########## Beside the inventory ##########
inv_file <- Sys.getenv("ROK_INVENTORY")
if (inv_file == "") {
  cat("ROK_INVENTORY is not set: no comparison with the inventory.\n")
} else {
  inv <- rok_inventory_table(inv_file, res$tables$inventory_rows)
  chk <- rok_inventory_check(v, res$tables$crosswalk, inv,
                             tol_abs = get0("rok_check_tol_abs", ifnotfound = c(CO2 = 0.5, GHG = 0.5, other = 0.05)),
                             tol_rel = get0("rok_check_tol_rel", ifnotfound = 0.01), explained = res$tables$explained)
  utils::write.csv(chk, file.path(output_dir, paste0(run_name, "_inventory_check.csv")), row.names = FALSE)
  for (scen in unique(chk$scenario)) for (gas in unique(chk$gas)) {
    x <- chk[chk$scenario == scen & chk$gas == gas, ]
    w <- stats::reshape(x[, c("group", "year", "diff")], idvar = "group", timevar = "year", direction = "wide")
    names(w) <- sub("^diff\\.", "", names(w))
    w[-1] <- lapply(w[-1], function(col) formatC(col, format = "f", digits = if (gas %in% c("CO2", "GHG")) 2 else 3, flag = "+"))
    cat("\nReport minus inventory, ", gas, ", Mt CO2-eq (", scen, "):\n", sep = "")
    print(w, row.names = FALSE, right = TRUE)
    ok <- tapply(x$within, x$year, sum); n <- tapply(x$within, x$year, length); ex <- tapply(x$explained, x$year, sum)
    cat("Groups within the tolerance:", paste(sprintf("%s: %d of %d%s", names(ok), ok, n, ifelse(ex > 0, sprintf(" (%d explained)", ex), "")), collapse = "; "), "\n")
  }
  open <- chk[!chk$within & !chk$explained, ]
  cat("\nInventory check: ", nrow(chk), " rows, ", sum(chk$within), " within the tolerance, ", sum(chk$explained), " explained, ", nrow(open), " open\n", sep = "")
  if (nrow(open) > 0) print(open[, c("gas", "group", "year", "inventory", "report", "diff")], row.names = FALSE)
  stale <- chk[chk$note == "listed as explained, now within the tolerance", ]
  if (nrow(stale) > 0) cat("Listed in inventory_explained.csv but within the tolerance:", paste(stale$gas, stale$group, stale$year, collapse = "; "), "\n")
}
########## Sums ##########
# Every total against the sum of its parts (kaist/core/checksum.R) on the report of this step. A complete group that
# does not add up must be in data/checksum_known.csv with its reason.
source(file.path(getwd(), "kaist/core/checksum.R"))
# F-gases by node for the Kyoto check: the amounts this step books in the Kyoto row of each node (the template has
# F-gases only as a total, so a Kyoto node with F-gases would otherwise differ from its CO2, CH4 and N2O by them).
# A report of this region alone has World rows equal to its own (the step carries its changes there too), so World
# gets the same rows; in a report of more regions World keeps its F-gases without a row (partial, as before).
fk <- res$fgas$kyoto[res$fgas$kyoto$var != "Emissions|Kyoto Gases", ]
cs_extra <- NULL
if (nrow(fk) > 0) {
  regs <- if (setequal(unique(res$report$Region), c(target_region, "World"))) c(target_region, "World") else target_region
  cs_extra <- do.call(rbind, lapply(regs, function(rg) data.frame(Model = unique(res$report$Model)[1], Scenario = fk$scenario, Region = rg,
    Variable = sub("^Emissions\\|Kyoto Gases", "Emissions|F-Gases", fk$var), Unit = "Mt CO2-equiv/yr", year = as.character(fk$year),
    value = fk$value, stringsAsFactors = FALSE)))
}
if (!is.null(cs_extra)) utils::write.csv(cs_extra, file.path(output_dir, paste0(run_name, "_inventory_fgas_nodes.csv")), row.names = FALSE)
cs <- run_checksum(file.path(output_dir, paste0(run_name, "_inventory.csv")), file.path(output_dir, paste0(run_name, "_inventory")), version = version,
                   extra = cs_extra)
if (!is.null(cs)) {
  known <- utils::read.csv(file.path(getwd(), "kaist/rok/data/checksum_known.csv"), comment.char = "#", stringsAsFactors = FALSE)
  off <- cs[grepl("^other", cs$status) & (is.na(cs$partial) | cs$partial == ""), ]
  is_known <- paste(off$total, off$group) %in% paste(known$total, known$group)
  cat("\nSums: ", nrow(cs), " checks, ", sum(cs$status == "ok"), " add up; complete groups that do not: ", nrow(off), ", of which ", sum(is_known),
      " with a reason in checksum_known.csv, ", sum(!is_known), " open\n", sep = "")
  if (any(!is_known)) print(off[!is_known, c("total", "group", "max_other", "at")], row.names = FALSE)
  gone <- known[!paste(known$total, known$group) %in% paste(off$total, off$group), ]
  if (nrow(gone) > 0) cat("Listed in checksum_known.csv but adding up now:", paste0(gone$total, " [", gone$group, "]", collapse = "; "), "\n")
}

cat("\n=== GCAM-ROK step 2 complete ===\n")
