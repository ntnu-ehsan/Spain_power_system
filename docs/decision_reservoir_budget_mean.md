# Decision: reservoir budget = mean SDDP release over all climate years

Decided 2026-12-14. Applies to the 2035 scenario chains (Trinity and NECPEssentials) and to every
later SDDP export.

## What the budget is

The market gates (DA, ID2/ID3 and CID, all via `solve_da`) cap the Spanish reservoir-hydro energy
of the study day:

    sum_t sum_{i in reservoir} p_it  <=  E_d

`E_d` comes from the SDDP turbine schedule `Data/TurbineSchedule_sddp4_<label>.csv`
(`bellman.jl` → `reservoir_day_budget`, basis `"week"`). It is the release of the weekly stage that
contains day d, divided by 7.

## Decision

The turbine schedule, and therefore `E_d`, is the **mean release over one simulated trajectory per
climate year**: 37 `SDDP.Historical` passes with equal weights. It is not the release of a single
trajectory (`sim_year` = 1982).

    E_d = (1/7) · (1/37) · Σ_ω Σ_{b in week(d)} Δb · u_ES,b(ω)

## Why

A single trajectory is one weather realisation. In NECPEssentials the 1982 trajectory (EMPIRE
weather 2015) releases almost nothing from late April to early July 2025. The policy refills the
reservoir under 70 GW of solar and 115 EUR/MWh gas. ES reservoir release per week (GWh):

| stage | 31 (Feb) | 43 | 45 | 47 | 50 (17–23 Jun) | 52 |
|---|---|---|---|---|---|---|
| NECP, 1982 path | 1 145 | 2 | 0 | 0 | **0** | 0 |
| Trinity, 1982 path | 1 040 | 10 | 0 | 602 | 308 | 480 |

As a result, the June market week of NECP had a reservoir budget of **0 GWh/day**. Reservoir hydro
could not produce in any hour, including the evening peak. That decision came from 2015 weather,
while the market week itself is simulated with 2017 weather. The expected release over all climate
years removes this dependence on one arbitrary path.

## Implementation

- `midterm_sddp4.jl`: `[midterm4].turbine_basis = "mean"` (default) or `"sim_year"` (old
  behaviour). The `Turbine_*_MW` columns hold the across-path mean of each hour.
- The volume trajectory (`volume_out`, and therefore V_ES at which the cuts are read) still comes
  from the `sim_year` path. Whether it should also become a mean is an open question.
- No retraining is needed for this change alone. `julia midterm_sddp4.jl export` re-exports from the
  saved cuts. The SDDP must, however, be retrained anyway because the EMPIRE availability factors
  (same date) change the model.

## Paper

Described in `Paper/4_method_revised.tex`, Section "Market clearing model" (equation
`eq:market_budget`). The paper sources are on the main checkout, branch `prestrip-backup`.
