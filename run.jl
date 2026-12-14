# ============================================================
# Run driver: executes the phases selected in config/run.toml
# ============================================================
#   julia --project=. run.jl
#
# [run].phases = ["sddp", "market"] trains the mid-term SDDP and then runs the
# market chain on the cuts it just wrote; ["sddp"] or ["market"] runs one.
# Each phase is a separate Julia process (midterm_sddp4.jl, run_opf.jl) that
# reads the same merged configuration, so output streams straight to this
# terminal.  To keep a log as well:
#   julia --project=. run.jl 2>&1 | tee results/run_<scenario>.log
#
# Environment overrides: SPAIN_PHASES="sddp,market", SPAIN_SCENARIO,
# SPAIN_OVERLAY, SPAIN_CONFIG (see config/run.toml).
# ============================================================

include("config_loader.jl")

const SCRIPTS = Dict("sddp" => "midterm_sddp4.jl", "market" => "run_opf.jl")

cfg = load_config()
cfg["_meta"]["legacy"] && error("run.jl needs a run file with a [run] table, " *
                                "not a complete legacy config")
run_cfg = TOML.parsefile(get(ENV, "SPAIN_CONFIG", joinpath(@__DIR__, "config", "run.toml")))["run"]
phases = let e = strip(get(ENV, "SPAIN_PHASES", ""))
    isempty(e) ? String.(run_cfg["phases"]) : String.(strip.(split(e, ",")))
end
for p in phases
    haskey(SCRIPTS, p) || error("config: unknown phase \"$p\" — use \"sddp\" and/or \"market\"")
end
issubset(["sddp", "market"], phases) && findfirst(==("market"), phases) < findfirst(==("sddp"), phases) &&
    error("config: [run].phases runs the market before the SDDP it depends on")

println("Phases         : ", join(phases, " → "))
print_config_summary(cfg)

# Pin the scenario and overlays resolved here so every phase sees the same set.
env = copy(ENV)
env["SPAIN_SCENARIO"] = cfg["_meta"]["scenario"]

julia = Base.julia_cmd()
for p in phases
    println("\n", "="^70, "\n", "Phase $p: ", SCRIPTS[p], "\n", "="^70)
    t0 = time()
    proc = run(ignorestatus(setenv(`$julia --project=$(@__DIR__) $(joinpath(@__DIR__, SCRIPTS[p]))`, env)))
    mins = round((time() - t0) / 60; digits = 1)
    if proc.exitcode != 0
        println("Phase $p FAILED (exit $(proc.exitcode)) after $mins min — later phases skipped")
        exit(proc.exitcode)
    end
    println("Phase $p done in $mins min")
end
