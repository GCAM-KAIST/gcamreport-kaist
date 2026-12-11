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
#   {run_name}_inventory_check.csv      gas, inventory group and year: inventory, report, difference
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
                             tol_rel = get0("rok_check_tol_rel", ifnotfound = 0.01))
  utils::write.csv(chk, file.path(output_dir, paste0(run_name, "_inventory_check.csv")), row.names = FALSE)
  for (scen in unique(chk$scenario)) for (gas in unique(chk$gas)) {
    x <- chk[chk$scenario == scen & chk$gas == gas, ]
    w <- stats::reshape(x[, c("group", "year", "diff")], idvar = "group", timevar = "year", direction = "wide")
    names(w) <- sub("^diff\\.", "", names(w))
    w[-1] <- lapply(w[-1], function(col) formatC(col, format = "f", digits = if (gas %in% c("CO2", "GHG")) 2 else 3, flag = "+"))
    cat("\nReport minus inventory, ", gas, ", Mt CO2-eq (", scen, "):\n", sep = "")
    print(w, row.names = FALSE, right = TRUE)
    ok <- tapply(x$within, x$year, sum); n <- tapply(x$within, x$year, length)
    cat("Groups within the tolerance:", paste(sprintf("%s: %d of %d", names(ok), ok, n), collapse = "; "), "\n")
  }
}
cat("\n=== GCAM-ROK step 2 complete ===\n")
