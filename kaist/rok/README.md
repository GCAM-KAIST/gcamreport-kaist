# GCAM-ROK: report variables by inventory category

GCAM-ROK is GCAM 9.1 with the Korean changes (national energy balance and inventory in the base years, industrial
steam, autoproducers, district heat plants, the chemical routes, bilateral trade of materials and fuels). This folder
makes the report run on its databases and links the IAMC variables of South Korea to the categories of the national
inventory (GIR, 2006 IPCC Guidelines), so that for the historical years the report equals the inventory category by
category, each on its own: `Emissions|CO2|Energy|Demand|Industry|Iron and Steel` is 1.A.2.a, and 2.C.1 is
`Emissions|CO2|Industrial Processes|Iron and Steel`.

## Run

From the repository root, with the folder of the database in `ROK_DB_PATH`:

```
export ROK_DB_PATH=<folder with the BaseX database>
export ROK_OUTPUT_DIR=<output folder>            # optional
export ROK_INVENTORY=<GIR summary workbook .xlsx> # optional, for the comparison
kaist/rok/run_rok.sh kaist/rok/config/rok9_r26a.R
```

- step 1 is the core script (`kaist/core/step1_generate_report.R`) with the GCAM-ROK overrides of `functions.R`;
- step 2 (`step2_inventory.R`) rebuilds South Korea's emission rows by inventory category and compares them with the
  inventory. `--from 2` skips step 1.

The settings file queries South Korea only (step 1 takes about a minute); `ROK_REGIONS=All` asks for every region.
Both have been run: South Korea's rows are the same, the World rows move by the changes of the regions.

The KMIP pipeline (`kaist/kmip` steps 2 to 5) runs with the same settings file: the inventory step is then part of its
step 2 (see "KMIP pipeline" below).

## Step 1 on a GCAM-ROK database

The package joins every query strictly to its maps, and GCAM-ROK has names that GCAM 9.1 does not have.

- `data/rok_map_rows.csv` holds the rows these names need: 397 names in 13 maps, one line each, either "reported
  like an existing key" or with its variables (no commas inside a field). `patch_project_data()` adds them in memory
  after the KAIST overrides.
- `tools/list_mapping_gaps.R` lists every missing name of a project in one pass (the package stops at the first).
  A new technology in the model means a new line in the table.
- `data/rok_queries.xml` adds three queries to the project: NF3, the LULUCF inventory adjustment (for the KMIP module
  b9) and the output of the chemical routes by technology.
- One query of the package is changed for databases built before run r26a ("ag import vs. domestic supply"): the
  carbon carrier inputs were labelled Mt, and one of them sits on `regional natural gas`, whose nested subsectors
  stop ModelInterface in that query. From r26a the carriers are labelled GtC and the query runs as it is.
- The final energy query ("final energy consumption by sector and fuel") also reads the sectors `HVC olefins`,
  `HVC aromatics` and `cracker furnace`. They consume final energy but carry no final-energy keyword in the model, so
  the query did not see them. Their naphtha and LPG go to `Final Energy|Non-Energy Use|Chemicals`, the fuel of crackers
  and furnaces to `Final Energy|Industry|Chemicals`; their inputs of `chemical energy use` and `cracker furnace` are not
  reported (the fuels of those sectors are). On run r26a this adds 2.3 EJ to South Korea's final energy in 2021 (non-energy
  use 0.18 to 2.22 EJ; KEEI 2.44 EJ gross) and 20.6 EJ to the world's (non-energy use 18.5 to 38.5 EJ).
  Since R35 the furnaces burn the crackers' own fuel gas (`cracker fuel gas`, a Korean good): it is inside the crackers'
  naphtha and LPG, as in KEEI, and is not reported again as gas.
- The production query ("industry primary output by sector") reads the chemical routes (`HVC olefins` and
  `HVC aromatics`, Mt) for `Production|Chemicals|High-Value Chemicals` and leaves out `chemical energy use` and
  `chemical feedstocks`: the package renames every sector with "chemical" in its name to `chemical` and reports that
  output, in EJ, as high-value chemicals. On run r32a South Korea's production is 39.3 Mt in 2021 (KCIA: olefins
  21.7, aromatics 17.6) and 35.9 Mt in 2025 (KCIA 35.8), before 0.53 (EJ).
- Capacity additions ("elec gen by gen tech and cooling tech and vintage") leave out the heat of district heat CHP:
  since R33 the plants give it as a secondary output named `district heat production`, and the package reads every
  output name of the plants as a technology.
- The generation query ("elec gen by gen tech") also reads electricity made outside the electricity sector: industrial
  cogeneration (the query names `industrial energy use`, a sector GCAM 9.1 no longer has, so this power was missing in
  every region), the CHP of `district heat production` and `industrial steam production`, and steelworks and refinery
  power (on-site power goes to `elect_td_ind`). On run r26a South Korea's generation in 2021 is 612.4 TWh against KEEI's
  615.3 (before 519.5): coal with steelworks gases 226.5 (KEEI 226.6), gas 177.7 (175.5), oil 7.3 (7.3), bioenergy 11.5
  (11.6), nuclear 158.0 (158.0).

## Step 2: emissions by inventory category

The package gives one variable to one technology. The inventory books some technologies in two categories, pooled
plants with their owners, and every F-gas in sector 2. The modules recompute the region's rows from the project,
following the package's own paths, with these rules:

**CO2** (`modules/inventory_co2.R`)

1. **Carriers in the model.** Every inventory category has its own carrier: a technology, or a named input of a
   technology. Blast furnace technologies carry 2.C.1 on the input `steel process carbon` and lime and other carbonate
   use (2.A.2-4) on `lime process carbon`; what is left of their CO2 is 1.A.2.a. One unit of a carrier input holds
   1000 Mt C (`data/rok_carbon_carriers.csv`).
2. **Owners of pooled plants.** The inventory reports an autoproducer's fuel with its owner. The model holds these
   plants pooled (`industrial steam production`, `autoproducer electricity`). Their CO2 goes to the owners by fuel and
   year (`data/kor_plant_owners_by_code.csv`: activity of a category in the common reporting tables minus the energy
   balance's final consumption; shares only). Years after the last table year take its shares.
3. **Map at the level where the category is one.** `data/rok_co2_map.csv` gives the variable by sector, subsector or
   technology (`*` = all).
   Since R35 South Korea's ammonia is the inventory's (2.B.1, naphtha and butane, plants closed in 2011) and goes to
   `Emissions|CO2|Industrial Processes|Chemicals|Ammonia`; since R36 its other industrial feedstocks carry 2.D (lubricant
   and paraffin wax use) to `Emissions|CO2|Product Use|Non-Energy Use`.
4. **Biogenic carbon stays with biomass technologies.** A sector's difference between the two CO2 queries is not
   spread over its coal, gas and oil technologies.

**CH4 and N2O** (`modules/inventory_gases.R`)

5. The package's path (emissions by subsector, its map, resource production), except that the fuel combustion of
   iron and steel, ammonia and the paper industry's biomass counts with manufacturing (1.A.2), not with industrial
   processes, and the N2O of fodder crops with agricultural soils (3.D), not with land (`data/rok_nonco2_map.csv`). With the table empty the function reproduces the package's rows exactly.

**F-gases and the Kyoto rows**

6. HFC, PFC and SF6 totals stay as the package reports them; NF3, which is not among the package's gases, is read
   with its own query. Each source has the node of its inventory category (`data/rok_fgas_nodes.csv`: cooling and
   other uses of HFCs under Product Use, electronics under Industrial Processes, electrical equipment under Product
   Use). The package books F-gases under energy demand or "Other".
7. The Kyoto rows are rebuilt as the sum of the gases at each node:
   `Kyoto|X = CO2|X + 28 x CH4|X + 265 x N2O|X + F-gases booked in X` (GWP of the package's table, AR5).

**Crosswalk and check**

8. `data/inventory_crosswalk.csv` links inventory categories to variables, by gas; `data/inventory_rows.csv` says where
   each category is in the GIR workbook. The check sums the variables by the crosswalk and sets them beside the
   inventory (tolerance 0.5 Mt for CO2 and the sector totals, 0.05 Mt for the other gases, or 1%).

The same change is carried to the World rows. The totals of CO2, CH4 and N2O do not move.

Outputs in the output folder: `{run}_inventory.csv/.xlsx` (the report), `{run}_inventory_variables.csv` (the modules'
variables for every model year from 1990; the report itself starts in 2005), `{run}_inventory_changes.csv` (old and
new value of every changed row), `{run}_inventory_check.csv`.

## What the package leaves out of the Kyoto rows

Found while rebuilding them; it holds for every region and is not specific to GCAM-ROK:

- **CO2 of resource production** (flaring and venting at oil, gas and coal production; in the CO2 rows under
  Energy|Supply|Fugitive) is not in the Kyoto rows: 968 Mt in 2021 over all regions (China 365, Russia 107).
- **CH4 and N2O of agricultural waste burning** are not in the Kyoto rows: 89 Mt CO2-eq in 2021 over all regions.
- With both, `Emissions|Kyoto Gases` of every region equals `CO2 + 28 x CH4 + 265 x N2O + F-Gases` to 0.001 Mt.

Step 2 adds both to the Kyoto rows of the other regions (`rok_kyoto_add_left_out()`); South Korea's are rebuilt.

## Reference run r26a

Mt CO2-eq, 2021:

| Inventory category | Inventory | Step 1 | Step 2 |
|---|---|---|---|
| 1.A.1.a Public electricity and heat, CO2 | 238.4 | 238.4 | 238.4 |
| 1.A.1.b + c Refining, other energy industries, CO2 | 19.8 | 19.9 | 20.3 |
| 1.A.2.a Iron and steel, CO2 | 81.5 | 107.9 | 81.5 |
| 1.A.2.c Chemicals, CO2 | 25.8 | 11.4 | 25.8 |
| 1.A.2.f Non-metallic minerals, CO2 | 14.0 | 0.0 | 14.0 |
| 1.A.2.b, d, e, g Other manufacturing, CO2 | 33.7 | 65.4 | 33.6 |
| 2.C.1 Iron and steel production, CO2 | 22.2 | 0.0 | 22.2 |
| 1 Energy, all gases | 569.1 | | 568.9 |
| 2 Industrial processes and product use, all gases | 127.8 | | 127.3 |
| 3 Agriculture, all gases | 22.3 | | 22.1 |
| 5 Waste, all gases | 18.7 | | 18.7 |
| Total without LULUCF | 737.9 | | 737.1 |

Groups within the tolerance in 2005, 2010, 2015, 2021: CO2 11, 15, 15, 19 of 19; CH4 13 of 14 in every year; N2O 13 of
14 in every year (the group outside is the memo item, international bunkers). Before 2021 the CO2 differences are the
model's (refinery-owned plants counted twice, ammonia's process carbon booked with its fuel, briquettes of services
booked in residential).

## KMIP pipeline

`kaist/kmip` steps 2 to 5 run on a GCAM-ROK report with the same settings file. Small hooks were added to them:

- `step2_adjust.R`: `patch_project_data()` as in step 1; `project_step2(data, prj)` on all regions before Part B;
  `project_step2_korea()` on the Korea data; `step2_skip` names modules to leave out.
  - `project_step2` runs the inventory step.
  - GCAM-ROK leaves out a6 (relabels that row as EJ) and b6 (steel process CO2 by a fixed factor: the model carries
    2.C.1, and `project_step2_korea` fills the row the KMIP mapping reads from it).
- `step3_template.R`: in the submission workbook a value whose unit cannot be converted carries its own unit (it was
  written under the template's unit).
- `step4_check.R` and `modules/00_utils.R`: the project's map rows and `project_check_exceptions` are used; the b6
  identity is skipped with b6. `modules/validate/v_tables.R`: `Emissions|CO2` has Waste and Product Use among its parts
  (both are rows of the package's template).
- Settings: `bunker_mode <- "intl"` (international aviation and shipping are sectors of their own).

On run r26a steps 2 to 5 complete and step 4 has no FAIL: C passes; A warns on one key the KAIST maps report as
NoReported; B on the carbon price (none in the reference, module a1); D on 36 template rows whose variable the reference
does not have (CCS, direct air capture, carbon price, geothermal, hydrogen from coal, a few small flows) and on the
chemical production row (below). After step 2 the Korea rows give energy 568.9, industrial processes and product use
127.3, agriculture 22.1, waste 18.7 and land use -38.9 Mt CO2-eq in 2021 (the last with the LULUCF adjustment of module
b9).

## Files

- `config/rok9_r26a.R`: run settings (paths from the environment).
- `functions.R`: `patch_project_data()`, `rok_inventory_step()`, the hooks of the KMIP pipeline.
- `step2_inventory.R`, `run_rok.sh`.
- `modules/inventory_co2.R`, `modules/inventory_gases.R`, `modules/inventory_workbook.R` (reader of the GIR workbook).
- `data/`: the tables named above. No inventory values.
- `tools/list_mapping_gaps.R`.
- `tests/test_inventory_co2.R <query csv dir> <reference csv>`: `rok_co2_variables()` against a reference
  implementation outside this repository (same run: largest difference below 1e-12 Mt CO2 over 396 variable-years).
  `tests/test_report_rows.R`: the functions that write the report rows, on small made-up tables.

## Limits and next

- Categories without a carrier in the model: 1.A.1.c, 1.A.5, 1.A.2.b, 1.A.3.e, 2.B.1, 2.D (CO2); refineries and
  manufacturing are one group for CH4 and N2O; enteric fermentation and manure management are one input per animal
  product.
- The template has no sub-industries under energy demand for CH4 and N2O, and no variable for NF3 (it is inside the
  Kyoto rows only).
- International bunkers are a memo item of the inventory: the rows stay under `Energy|Demand|Bunkers`; the KMIP module
  b1 takes them out of the totals.
- Secondary energy of district heat has no split by fuel (the plants are in `district heat production`).
- The cement technologies with less clinker (SCM, LC3, carbonatable) book carbon as not emitted in the sequestration
  query; it is not reported as capture. Feedstock carbon kept in chemical products is not reported as removal.
- KMIP: the template asks for `Production|Chemicals` in EJ/yr; GCAM-ROK reports it in Mt/yr (high-value chemicals and
  ammonia, 39.7 Mt in 2021), and the unit column of the submission says so. Production of iron and of nitrogen
  fertilizer have no row yet.
