# Seasonal reservoirs: initial fill and minimum volume

Used by the mid-term SDDP model (`midterm_sddp4.jl`), configured in
`config.toml` → `[midterm4.reservoir]`. The model horizon starts on
`[bellman].bgn_date` = 2 July 2024.

## Initial fill (`fill0`)

| Zone | Fill | Model volume `vmax` | Initial volume `v0` | Source |
|---|---|---|---|---|
| ES | 72.4 % | 16.41 TWh | 11.88 TWh | REE, hydroelectric reserves, 30 June 2024 [1] |
| FR | 81 % | 3.60 TWh | 2.92 TWh | *reference to be added* |
| EU | 65 % | 145 TWh | 94.3 TWh | assumption (no observation) |

**Spain.** REE's daily balance for the peninsular system on 30 June 2024 reports
13,422 GWh stored out of a total reserve capacity of 18,538 GWh (72.4 %). The
annual regime reservoirs were at 76.0 % (6,816 / 8,967 GWh) and the hyperannual
ones at 69.0 % (6,606 / 9,571 GWh). The model applies the *fraction* (72.4 %)
to its own reservoir size (16.41 TWh, from `Data/smspp_in/SS_SeasonalStorage.csv`),
not the absolute 13.4 TWh, because REE's reserve capacity (18.5 TWh) is larger
than the modelled reservoir. This replaces the earlier 30 % (`InitialVolume`
4.92 TWh in `SS_SeasonalStorage.csv`).

**France.** 81 % full at the start of the horizon. *Source and date to be added.*

Because the end-of-horizon target is `end_fill × v0` (unchanged, `end_fill = 1.0`,
`end_penalty = 150 EUR/MWh`), raising `v0` also raises the volume the policy
aims to return to at the end of the horizon.

## Minimum volume (`vmin_frac`, `vmin_penalty`)

Without a lower bound, the policy drained the ES and FR reservoirs to zero in
February–March 2025 (Trinity: ES ~820 h near zero; NECPEssentials: FR ~440 h),
just before the spring inflow peak. Real reservoirs are not run empty: operators
hold back water for its future value and for irrigation, minimum dam levels and
environmental flows.

The model adds a **soft** floor at 20 % of `vmax` for ES, FR and EU. Each
weekly stage pays 1000 EUR per MWh by which the end-of-week volume is below the
floor. The penalty is above every thermal marginal cost and below the value of
lost load (3000 EUR/MWh). So the reservoir goes under the floor only after all
thermal capacity is used, and never instead of load shedding. Because the floor
is soft, very dry climate years stay feasible.

## References

[1] Red Eléctrica (REE), *Balance diario — Sistema peninsular, 30/06/2024*,
hydroelectric reserves.
https://www.ree.es/en/balance-diario/peninsula/2024/06/30 (accessed 8 October 2026).
