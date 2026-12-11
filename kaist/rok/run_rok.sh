#!/bin/sh
# GCAM-ROK: step1 (gcamreport on the database) and step2 (CO2 by inventory category), in one command.
# usage (repo root): kaist/rok/run_rok.sh kaist/rok/config/<run>.R [--from 2]
# Needs ROK_DB_PATH; ROK_OUTPUT_DIR, ROK_INVENTORY and ROK_REGIONS are optional (see the settings file).
set -e
[ -n "$1" ] || { echo "usage: kaist/rok/run_rok.sh <settings file> [--from 2]"; exit 1; }
export KAIST_CONFIG="$1"
if [ "$2" != "--from" ] || [ "$3" != "2" ]; then
  Rscript kaist/core/step1_generate_report.R
fi
Rscript kaist/rok/step2_inventory.R
