################################################################################
# List, in one pass, every name of a project (.dat) that the package's maps do
# not have. generate_report() stops at the first strict join that fails; here
# each report variable is loaded on its own and every failure is collected.
#
# usage (repo root):
#   KAIST_CONFIG=<settings file> Rscript kaist/rok/tools/list_mapping_gaps.R [<project .dat>] [<out csv>]
# Without a project file the newest {run_name}_project_*.dat of output_dir is used.
# A variable that fails only because one it depends on failed is listed as
# "follows"; fix the maps, run again, until the list is empty.
################################################################################

source(file.path(getwd(), "kaist/core/config.R"))
args <- commandArgs(trailingOnly = TRUE)
if (length(args) >= 1 && nzchar(args[1])) {
  prj_file <- args[1]
} else {
  f <- list.files(output_dir, pattern = paste0("^", run_name, "_project_.*\\.dat$"), full.names = TRUE)
  if (length(f) == 0) stop("No project file in ", output_dir, call. = FALSE)
  prj_file <- f[order(file.mtime(f), decreasing = TRUE)[1]]
}
out_csv <- if (length(args) >= 2) args[2] else file.path(output_dir, "mapping_gaps.csv")

devtools::load_all(".", reset = TRUE)
patch_gcam_data(paste0("v", version_number))
if (exists("patch_project_data", mode = "function")) {
  patch_project_data(paste0("v", version_number))
  inject_kaist_data()
}
suppressMessages({library(dplyr); library(rgcam)})

ns <- asNamespace("gcamreport")
load_one <- get("load_variable", envir = ns)
gaps <- list()
take_details <- function() {
  d <- NULL
  for (e in list(globalenv(), ns)) {
    if (exists("left_join_strict_details", envir = e, inherits = FALSE)) {
      d <- get("left_join_strict_details", envir = e)
      rm("left_join_strict_details", envir = e)
    }
  }
  d
}
load_caught <- function(var, GCAM_version = "v8.2", GWP_version = "AR5") {
  tryCatch(load_one(var, GCAM_version, GWP_version), error = function(e) {
    msg <- conditionMessage(e)
    strict <- grepl("do not have matching keys", msg, fixed = TRUE)
    gaps[[length(gaps) + 1]] <<- list(variable = as.character(var$name), strict = strict,
                                      mapping = if (strict) sub(".*the mapping (\\S*) miss.*", "\\1", gsub("\n", " ", msg)) else "",
                                      message = msg, details = if (strict) take_details() else NULL)
    invisible(NULL)
  })
}
if (bindingIsLocked("load_variable", ns)) unlockBinding("load_variable", ns)
assign("load_variable", load_caught, envir = ns)

end <- tryCatch({
  generate_report(prj_name = prj_file, scenarios = scenarios, final_year = final_year,
                  GCAM_version = paste0("v", version_number), desired_variables = desired_variables,
                  desired_regions = desired_regions, ignore = get0("ignore_markets", ifnotfound = NULL),
                  save_output = FALSE, launch_ui = FALSE)
  "report built"
}, error = function(e) paste("after the variables:", conditionMessage(e)))

rows <- list()
cat("\n================ mapping gaps ================\n")
for (g in gaps) {
  if (!g$strict) next
  d <- as.data.frame(g$details, stringsAsFactors = FALSE)
  cat(sprintf("\n-- %s (mapping %s): %d key(s)\n", g$variable, g$mapping, nrow(d)))
  print(d, row.names = FALSE, right = FALSE)
  rows[[length(rows) + 1]] <- data.frame(variable = g$variable, mapping = g$mapping,
                                         keys = paste(names(d), collapse = ";"),
                                         value = apply(d, 1, function(x) paste(x, collapse = ";")), stringsAsFactors = FALSE)
}
other <- Filter(function(g) !g$strict, gaps)
if (length(other) > 0) {
  cat("\n-- other failures (most follow from a gap above):\n")
  for (g in other) cat(sprintf("   %s: %s\n", g$variable, substr(gsub("\\s+", " ", g$message), 1, 160)))
}
cat(sprintf("\n%d variable(s) with a mapping gap, %d other failure(s); %s\n",
            sum(vapply(gaps, function(g) g$strict, logical(1))), length(other), substr(end, 1, 200)))
if (length(rows) > 0) write.csv(do.call(rbind, rows), out_csv, row.names = FALSE) else if (file.exists(out_csv)) file.remove(out_csv)
