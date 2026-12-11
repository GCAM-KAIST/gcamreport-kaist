################################################################################
# Run settings: rok9_r26a (GCAM-ROK reference run r26a; GCAM 9.1 with the Korean changes).
# Used through the loader: KAIST_CONFIG=kaist/rok/config/rok9_r26a.R Rscript <step script>
# The folder of the BaseX database, the output folder and the inventory workbook are read
# from the environment, so that no local path is kept in the repository:
#   ROK_DB_PATH      folder that holds the database named below
#   ROK_OUTPUT_DIR   where the report files go (default {db_path}/{db_name}_output)
#   ROK_INVENTORY    GIR summary workbook, 2006 IPCC Guidelines (for the inventory check)
#   ROK_REGIONS      regions to query, separated by ";" (default South Korea; All = every region)
################################################################################

run_name <- "rok9_r26a"

db_path <- Sys.getenv("ROK_DB_PATH")
if (db_path == "") stop("Set ROK_DB_PATH to the folder that holds the GCAM-ROK BaseX database.", call. = FALSE)
db_name <- "database_basexdbREF2050_KOR_r26a"
if (Sys.getenv("ROK_OUTPUT_DIR") != "") output_dir <- Sys.getenv("ROK_OUTPUT_DIR")

target_region  <- "South Korea"
start_year     <- 2005
final_year     <- 2050
version_number <- "9.1"

scenarios         <- "Reference_KOR_r26a"
desired_variables <- "All"
desired_regions   <- if (Sys.getenv("ROK_REGIONS") != "") strsplit(Sys.getenv("ROK_REGIONS"), ";", fixed = TRUE)[[1]] else "South Korea"

# Queries that step1 adds to the project (NF3).
project_queries <- file.path(getwd(), "kaist/rok/data/rok_queries.xml")

# GCAM-ROK data overrides (patch_project_data) and the inventory method.
source(file.path(getwd(), "kaist/rok/functions.R"))

# === KMIP pipeline (kaist/kmip step2 to step5) ================================
# The inventory step runs inside step2 (project_step2 in kaist/rok/functions.R).
step2_skip    <- c("a6", "b6")   # a6: the chemical routes are in Mt; b6: steel process CO2 is in the model, not a fixed factor
bunker_mode   <- "intl"     # international aviation and shipping are sectors of their own in GCAM-ROK
ref_scenario  <- NULL
verbose_debug <- FALSE
plot_measures <- "Net"
plot_start_year <- 2005
# step4 check (as the KMIP settings files)
check_tol_rel_a <- 1e-2
check_tol_rel_b <- 1e-6
check_tol_rel_c <- 1e-6
check_tol_rel_d <- 1e-6
check_strict <- FALSE
check_checkpoints <- c("A", "B", "C", "D")
