################################################################################
# Step 2: Adjust the report (Korea rules, capacity, prices)
#
# PURPOSE:
#   Post-process GCAM report data with additional queries and calculations.
#   - Part A: All Regions (CO2 prices, battery storage, Gen_III_Korea fix)
#   - Part B: Korea Only (emissions reallocation, primary energy calculations)
#
# PREREQUISITES:
#   1. Run kaist/core/step1_generate_report.R successfully
#   2. Coefficient files in kaist/kmip/data/
#
# OUTPUT:
#   - {run_name}.csv: Updated data for all regions
#   - {run_name}_korea.csv: Korea data with additional calculations
#
# NEXT STEP:
#   - kaist/kmip/step3_template.R (or make_mapping.R when the template changes)
#
################################################################################

########## Load Configuration ##########
source(file.path(getwd(), "kaist/core/config.R"))
########################################

########## Project File (.prj) ##########
# Auto-find latest project file from step1
prj_files <- list.files(output_dir, pattern = paste0("^", run_name, "_project_.*\\.dat$"), full.names = TRUE)
if (length(prj_files) > 0) {
  prj_file <- prj_files[order(file.mtime(prj_files), decreasing = TRUE)[1]]
  cat("Using project file:", basename(prj_file), "\n")
} else {
  stop("No project file found. Run step1_generate_report.R first.")
}
#########################################

########## Libraries ##########
devtools::load_all(".", reset = TRUE)
# KAIST data overrides, in memory only (kaist/core/functions.R::patch_gcam_data).
# Must run after load_all.
patch_gcam_data(paste0("v", version_number))
# Project hook, as in step1: data overrides that belong to one project.
if (exists("patch_project_data", mode = "function")) {
  patch_project_data(paste0("v", version_number))
  inject_kaist_data()
}
library(dplyr)
library(tidyr)
library(readxl)
library(rgcam)
################################

########## Load KAIST step2 modules ##########
# One file per adjustment (a* = Part A all regions, b* = Part B Korea only).
# Module files only define functions; sourcing them executes nothing.
for (f in list.files(file.path(getwd(), "kaist/kmip/modules"), pattern = "\\.R$", full.names = TRUE)) {
  source(f)
}
##############################################

########## Load Data ##########
excel_file <- file.path(output_dir, paste0(run_name, ".xlsx"))
data <- read_excel(excel_file)

prj <- loadProject(prj_file)

gcam_vars <- available_variables_with_units(print = FALSE, GCAM_version = paste0("v", version_number))
write.csv(gcam_vars, file.path(output_dir, "gcam_available_variables.csv"), row.names = FALSE)
###############################


################################################################################
# PART A: All Regions Processing
################################################################################

########## Shared Part A inputs ##########
# cf tables come patched from patch_gcam_data() above (South Korea
# renewable CF overrides + Korea conventional CFs), so they are used as loaded.
# load_gcam_rda (modules/00_utils.R) picks the file matching version_number.
cf_rgn  <- load_gcam_rda("cf_rgn")
cf_gcam <- load_gcam_rda("cf_gcam")
# No cf_rgn overrides for this version (e.g. v9.1): add the Korea CFs here,
# reusing the v7.0 South Korea renewable values.
ov_cf <- kaist_overrides[[paste0("v", version_number)]]
if (is.null(ov_cf$cf_rgn_sk_renewable) && !isTRUE(ov_cf$cf_rgn_add_korea)) {
  sk_cf <- kaist_overrides[["v7.0"]]$cf_rgn_sk_renewable
  for (tech in names(sk_cf)) {
    sel <- cf_rgn$region == "South Korea" & cf_rgn$stub.technology == tech
    cf_rgn$capacity.factor[sel] <- sk_cf[[tech]]
  }
  cf_rgn <- add_korea_cf(cf_rgn)
  message("cf_rgn: Korea CFs added in memory (no overrides for v", version_number, ")")
}

# Generation by technology, shared by a2 (battery storage) and a3 (Gen III).
elec_gen <- getQuery(prj, "elec gen by gen tech")
##########################################

# a1: replace Price|Carbon rows from the "CO2 prices" query (skips if absent)
data <- add_carbon_price(data, prj)

# a2: build Capacity|...|Battery Storage rows from PV_storage / wind_storage
data <- add_battery_storage(data, elec_gen, cf_rgn)

# a3: add Gen_III_Korea to Primary Energy|Nuclear, then apply the 2.1x
# renewable primary energy multiplier (order matters: nuclear add first)
data <- add_gen3_nuclear(data, elec_gen)
data <- scale_renewable_primary(data)

# a4: recalculate Capacity|Electricity from vintage generation and correct
# CFs (gcamreport cf_iea bug fix; skips if the vintage query is absent)
data <- recalc_vintage_capacity(data, prj, cf_rgn, cf_gcam)

# a5: recompute parent capacity variables as the sum of their children
# (gcamreport double-counting bug fix; must run after a2/a4)
data <- enforce_capacity_consistency(data)

# a6: relabel High-Value Chemicals unit Mt/yr -> EJ/yr (gcamreport bug fix).
# Settings: step2_skip names modules to leave out, e.g. "a6" for a model whose chemical routes are in Mt.
if (!"a6" %in% get0("step2_skip", ifnotfound = character(0))) data <- fix_hvc_units(data)

# Project hook: a settings file may define project_step2(data, prj) for adjustments of one project that run on all
# regions before Part B (e.g. kaist/rok/functions.R: emission rows by inventory category).
if (exists("project_step2", mode = "function")) data <- project_step2(data, prj)

########## Save All Regions Data ##########
csv_file <- file.path(output_dir, paste0(run_name, ".csv"))
data <- data %>% mutate(across(where(is.numeric), ~replace_na(., 0)))
write.csv(data, csv_file, row.names = FALSE)
cat("Saved all regions data:", csv_file, "\n")
#########################################


################################################################################
# PART B: Korea-Specific Processing
################################################################################

# Keep only target_region and years within [start_year, final_year].
# Every b* module below assumes this Korea-only, year-trimmed data.
data_korea <- filter_region_years(data, target_region, start_year, final_year)

# b1: take international bunkers out of every total up to Emissions|{gas},
# including the Kyoto Gases (CO2eq) tree. bunker_mode "split" (default) first
# re-splits aviation/shipping by the Korean domestic ratios; "intl" is for
# databases built with the L154 split (Bunkers rows used as they are)
data_korea <- reallocate_all_bunker_emissions(
  data_korea, gases = c("CO2", "N2O", "CH4", "Kyoto Gases"))

# b2: derive Primary Energy|...|Hydrogen and Primary Energy|Biomass|Electricity
# rows from Secondary Energy using GCAM coefficient files in kaist/kmip/data/
data_korea <- add_primary_from_secondary(data_korea)

# b3: split Iron and Steel coal into Fuel / Feedstock (MT 2020 ratio)
data_korea <- split_steel_coal(data_korea, prj)

# b7: add Hybrid rows (GCAM "Hybrid Liquids") for LDV and Truck Energy Service;
# must run before b4 so they are converted to vehicles too
data_korea <- add_hybrid_vehicles(data_korea, prj)

# b4: convert transportation Energy Service (billion pkm/tkm) into thousand
# vehicles using MT 2020 reference vehicle counts; ref_scenario (config.R)
# anchors the conversion ratio, NULL falls back to the first scenario
data_korea <- add_vehicle_capacity(data_korea, ref_scenario)

# b5: split each sector's Liquids by the national biomass blend share --
# creates Final Energy|...|Biomass|Liquids rows AND scales the Liquids rows
# by (1 - share) so the biomass part is moved, not double-counted
data_korea <- split_biomass_liquids(data_korea)

# b6: split steel process emissions out of the steel CO2 row (needs b3).
# Settings: step2_skip names modules to leave out, e.g. "b6" for a model that carries steel process CO2 itself.
if (!"b6" %in% get0("step2_skip", ifnotfound = character(0))) data_korea <- add_steel_process_emissions(data_korea)

# b8: CCS by demand sector without feedstock carbon (geological storage only)
data_korea <- add_geological_ccs(data_korea, prj)

# b9: add the LULUCF inventory adjustment gas (CO2_LULUCF_adj, NMSF2 runs) to
# the CO2 / Kyoto AFOLU rows and totals; skips when the run has no such gas
data_korea <- add_lulucf_adjustment(data_korea, prj)

# b10: hydrogen import and grid electricity into electrolysis (central and
# onsite) from the inputs by tech query; independent of b2
data_korea <- add_hydrogen_rows(data_korea, prj)

# Project hook: project_step2_korea(data_korea, prj) for rows of one project in the Korea data.
if (exists("project_step2_korea", mode = "function")) data_korea <- project_step2_korea(data_korea, prj)

########## Save Korea Data ##########
korea_output <- file.path(output_dir, paste0(run_name, "_korea.csv"))
data_korea <- data_korea %>% mutate(across(where(is.numeric), ~replace_na(., 0)))
write.csv(data_korea, korea_output, row.names = FALSE, fileEncoding = "UTF-8")

cat("\n=== Step 2 Complete ===\n")
cat("All regions:", csv_file, "\n")
cat("Korea only:", korea_output, "\n")
cat("Next: Run kaist/kmip/step3_template.R (or make_mapping.R when the template changes)\n")
#########################################
