#!/usr/bin/env bash
# Sequential driver for the EMPIRE 2035 runs on Solstorm.
#
#   cd <repo>
#   bash cluster/run_all.sh 2>&1 | tee cluster/run_all.log
#
# Configuration: config/run.toml + config/sddp.toml + config/market.toml +
# config/scenarios/<scenario>.toml (+ SPAIN_OVERLAY), merged by
# config_loader.jl.  Nothing is generated; each phase prints the merged
# settings and writes them to results/ (effective_config*.toml).
#
# Phases
#   midterm  midterm_sddp4.jl  — Bellman cuts, volume/turbine/exchange schedules
#   chain    run_opf.jl        — DA → ID2 → ID3 → CID → BAL → AC redispatch
# The chain reads the cuts the midterm phase writes, so midterm must finish
# first for a given scenario.  Runs are strictly sequential: each Julia process
# holds ~1.5 GB and one Gurobi/Ipopt thread, and running two at once on one node
# gains nothing while risking the node's memory.
#
# Resuming
# A phase is skipped only when its output is NEWER than every file under
# config/ (and the overlay files).  Editing any config file therefore
# invalidates the results automatically; a restart after a crash still skips
# what the current config already finished.
#
# Env overrides
#   SCENARIOS  space-separated subset          (default: all four)
#   PHASES     "midterm", "chain", or both     (default: both)
#   FORCE      1 = redo everything regardless  (default: 0)
#   SPAIN_OVERLAY  extra config overlays, e.g. config/overlays/highs.toml
set -u
cd "$(dirname "$0")/.." || exit 1

SCENARIOS=${SCENARIOS:-"NECPEssentials Trinity REPowerEU++ GoRES"}
PHASES=${PHASES:-"midterm chain"}
FORCE=${FORCE:-0}
LOGS=cluster/logs
mkdir -p "$LOGS"

say() { echo "[$(date '+%F %T')] $*"; }

# A phase is complete when its last output exists: the exchange schedule for the
# midterm (written after the cuts, volume and turbine files), the redispatch
# summary for the chain.
done_marker() {
  case $1 in
    midterm) echo "Data/ExchangeSchedule_sddp4_$2.csv" ;;
    chain)   echo "results/$2/summary.csv" ;;
  esac
}

script_for() {
  case $1 in
    midterm) echo "midterm_sddp4.jl" ;;
    chain)   echo "run_opf.jl" ;;
  esac
}

say "scenarios: $SCENARIOS"
say "phases   : $PHASES"

fail=0
for scen in $SCENARIOS; do
  if [ ! -f "config/scenarios/${scen}.toml" ]; then
    say "MISSING config/scenarios/${scen}.toml"
    fail=1; continue
  fi
  # newest config file that can affect this run
  cfg=$(ls -t config/*.toml config/scenarios/*.toml $(echo "${SPAIN_OVERLAY:-}" | tr ',' ' ') 2>/dev/null | head -1)
  for phase in $PHASES; do
    marker=$(done_marker "$phase" "$scen")
    if [ "$FORCE" != "1" ] && [ -f "$marker" ] && [ "$marker" -nt "$cfg" ]; then
      say "SKIP  $scen/$phase — $marker is newer than $cfg"
      continue
    fi
    log="$LOGS/${scen}_${phase}.log"
    say "START $scen/$phase -> $log"
    start=$(date +%s)
    SPAIN_SCENARIO="$scen" julia --project=. "$(script_for "$phase")" 2>&1 | tee "$log"
    rc=${PIPESTATUS[0]}
    mins=$(( ($(date +%s) - start) / 60 ))
    if [ $rc -eq 0 ] && [ -f "$marker" ]; then
      say "OK    $scen/$phase in ${mins}m"
    else
      say "FAIL  $scen/$phase rc=$rc after ${mins}m — no $marker"
      tail -20 "$log" | sed 's/^/        /'
      fail=1
      # The chain depends on this scenario's cuts; skip it rather than run on stale ones.
      [ "$phase" = "midterm" ] && { say "SKIP  $scen/chain (its cuts are missing)"; break; }
    fi
  done
done

say "ALL DONE (exit $fail)"
exit $fail
