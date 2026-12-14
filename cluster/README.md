# Running the 2035 chain on Solstorm

Everything here is a thin wrapper around the two model scripts —
`midterm_sddp4.jl` and `run_opf.jl`. Both read the layered configuration in
`config/` (see the main README, *Configuration*); nothing is generated per run.

## Which settings a scenario uses

`config/scenarios/<label>.toml` lists what the scenario changes. The 2035
scenarios include `config/scenarios/2035_common.toml`:

| Setting | 2035 value | Why |
| ------- | ---------- | --- |
| `[shared].line_rating_factor` | `0.70` | the single N-1 factor, for branches, borders and the SDDP NTCs (decision 2026-12-14) |
| `[market.weeks.ntc].reliability_margin` | `1.0` | no extra NTC margin on top of the N-1 factor |
| `[sddp].end_penalty` | `0.0` | the terminal effect reaches back only to week ~74; the 52-week market window is clean without it |
| `[market.weeks]` | 2 sampled weeks, `cluster/sample_weeks_market_summer_winter.csv` | one winter and one summer peak-demand week, identical across scenarios |
| `[market.crossborder].enabled` | `false` | the 4-zone DA clears the exchange itself |
| `[market.redispatch].extra_line_scale_file` | per scenario | the reinforcement derived for that scenario |

The old "two fixed 2024 study days on the 2035 fleet" setup is the overlay
`config/overlays/fixed_study_days.toml`.

## Run it

```bash
git pull
bash cluster/run_all.sh 2>&1 | tee cluster/run_all.log
```

Each phase prints the merged settings (initial fill, minimum volume, N-1 factor,
solver, iterations, and every value a scenario/overlay file changed) at the top
of its log and writes them to `results/midterm4_effective_config_<label>.toml` or
`results/<label>/effective_config.toml`. Check those lines before leaving a long
run alone.

Runs are strictly sequential — each Julia process holds ~1.5 GB and one solver
thread, and two at once on one node gains nothing.

| Phase | Script | Writes |
| ----- | ------ | ------ |
| `midterm` | `midterm_sddp4.jl` | `Data/{BellmanValuesOUT,Volume_Scen0_OUT,TurbineSchedule,ExchangeSchedule}_sddp4_<label>.csv` |
| `chain` | `run_opf.jl` | `results/<label>/` |

The chain reads the cuts the midterm phase writes, so midterm runs first for each
scenario; if it fails, that scenario's chain is skipped rather than run on stale
cuts.

Subsets, overlays and re-runs:

```bash
SCENARIOS="Trinity NECPEssentials" bash cluster/run_all.sh
PHASES=midterm bash cluster/run_all.sh
SPAIN_OVERLAY=config/overlays/highs.toml bash cluster/run_all.sh   # no Gurobi licence
FORCE=1 bash cluster/run_all.sh
```

**Resuming.** A phase is skipped only when its output is *newer than every file
under `config/`* (and the overlays). Editing any config file therefore
invalidates the previous results automatically; a restart after a crash still
skips what the current config already finished.

## Data

`git pull` carries the code and `Data/power_unit_tech_params.csv`. The bulk
EMPIRE data is tracked but has **uncommitted local modifications** (~516 MB
across 40 files the code reads — the `ScenarioData/*.csv` series plus
`genInstalledCap.tab`, `marginal_costs.csv`, `transmissionInstalledCap.tab` and
the storage tabs), and `Data/ES/{load,Solar,Wind Onshore}` is not tracked at all
(1 083 files, 4.8 MB).

Rather than guess which copy is current, compare them:

```bash
bash cluster/check_data.sh > local.txt      # on the workstation
bash cluster/check_data.sh > cluster.txt    # on Solstorm
diff local.txt cluster.txt
```

Every differing line is a file to re-copy; `MISSING` means the run will fail
there rather than merely use stale input. `QUICK=1` compares size instead of
md5 — seconds instead of minutes.

## Selective DC reinforcement diagnostic

This is separate from `run_all.sh`. Run it inside an allocated cluster node
(or call it from the site's sbatch wrapper):

```bash
bash cluster/run_reinforcement_diag.sh NECPEssentials 10 2 1.5
```

The runner generates its ignored per-run config on the cluster, writes to a
separate directory such as
`results/NECPEssentials_diag_dc2_intra10_inter1p5_xbcountry_total_hourlyntc0p7_da_rd/`,
and then runs `derive_reinforcement.py`. The generated config uses DC
redispatch, `diagnostic_output = true`, hourly coordinated NTC with a 0.70
reliability margin, and no manual reinforcement list. ID2, ID3, CID, and
balancing are bypassed: the DA schedule and profiles feed redispatch directly.
The 2024 base settings (0.8 rating derate) and EMPIRE's nodal corridor capacities remain
fixed. The multiplier applies only to Spanish
branches whose endpoints are in the same NUTS3 region. The optional fourth
argument gives Spanish inter-NUTS3 corridors (including `NEWES_*`) a bounded
diagnostic allowance; `1.0` keeps the original EMPIRE-derived limits and `1.5`
allows 50% more capacity. International links, including `NEWXB_*`, remain
fixed.

The memory-bounded output path retains only `summary.csv` and one peak-loading
row per branch in `branch_peaks.csv`; it does not materialise the full
hours-by-branches/units/buses tables. The hourly NTC calculation uses the same
sign-consistent country-total boundary allocation as redispatch by default. Its
cache is reused only when the profiles, physical/commercial caps, reliability
margin, split mode, and cache schema all match.

Required SDDP outputs are checked before the run starts. If any branch still
eligible intrazonal branch still peaks at 99.9-100%, the derivation script
aborts; repeat with a larger intrazonal multiplier. Fixed EMPIRE corridors are
allowed to bind.
