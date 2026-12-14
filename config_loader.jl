# ============================================================
# Configuration loader
# ============================================================
# Builds the configuration dictionary that midterm_sddp4.jl and run_opf.jl read,
# from the layered files under config/:
#
#   config/run.toml               what to run (phases, scenario, overlays), the
#                                 [scenario] settings and the [shared] values
#                                 that the SDDP and the market chain must agree on
#   config/sddp.toml              [sddp]   — mid-term SDDP only
#   config/market.toml            [market] — market chain only
#   config/scenarios/<name>.toml  per-scenario differences (may `include` others)
#   overlays                      extra files applied last, e.g. config/local/pc.toml
#
# Layers are merged in that order; a later layer replaces only the keys it sets.
# The result is translated into the section layout the model scripts have
# always used ([midterm4], [bellman], [da], [network], ...), so the models do
# not need to know about the files.
#
# Rules enforced here:
#   • sddp.toml may only hold [sddp], market.toml only [market], run.toml only
#     [run]/[scenario]/[shared].
#   • A value that is shared (see SHARED_TARGETS) can only be set in a [shared]
#     table.  Setting its model-side twin under [sddp] or [market] is an error,
#     so the two models can never silently disagree.
#
# Environment overrides (used by cluster/run_all.sh and run.jl):
#   SPAIN_CONFIG    path of the run file (default config/run.toml).  A file
#                   without a [run] table is read as a complete legacy config
#                   (old config.toml layout) and returned unchanged.
#   SPAIN_SCENARIO  replaces [run].scenario
#   SPAIN_OVERLAY   comma-separated overlay files, appended after [run].overlays
# ============================================================

using TOML, Printf

const CONFIG_REPO_ROOT = @__DIR__

# Market sections: [market.<name>] in the new files ↔ [<name>] in the legacy layout.
const MARKET_SECTIONS = ("costs", "weeks", "network", "reactors", "load", "generators",
                         "bellman", "da", "id2", "id3", "cid", "balancing",
                         "crossborder", "redispatch")

# [shared] key path → every legacy path it is written to.  Each target is owned
# by [shared]; setting it from [sddp]/[market] is rejected.
const SHARED_TARGETS = Dict{String,Vector{String}}(
    "start_date"         => ["bellman.bgn_date"],
    "stage_hours"        => ["bellman.ssv_step"],
    "line_rating_factor" => ["network.line_rating_factor"],
    "es_coal_availability" => ["da.coal_availability"],
    "files.cuts"         => ["midterm4.cuts_out",    "bellman.bellman_file"],
    "files.volume"       => ["midterm4.volume_out",  "bellman.volume_file"],
    "files.turbine"      => ["midterm4.turbine_out", "bellman.turbine_file"],
    "files.exchange"     => ["midterm4.exchange_out", "bellman.exchange_file"],
    "availability"       => ["midterm4.availability"],
    "gas_cost"           => ["midterm4.gas_cost"],
    "gas_srmc"           => ["costs.gas_srmc"],
    "chp"                => ["chp"],
)

_flat(d, p = "") = begin
    o = Dict{String,Any}()
    for (k, v) in d
        kk = isempty(p) ? String(k) : p * "." * String(k)
        v isa AbstractDict ? merge!(o, _flat(v, kk)) : (o[kk] = v)
    end
    o
end

function _getpath(d, path)
    cur = d
    for k in split(path, ".")
        (cur isa AbstractDict && haskey(cur, k)) || return nothing
        cur = cur[k]
    end
    cur
end

function _setpath!(d, path, v)
    ks = split(path, ".")
    cur = d
    for k in ks[1:end-1]
        cur = get!(cur, String(k), Dict{String,Any}())
    end
    cur[String(ks[end])] = deepcopy(v)
end

# deep merge b into a (b wins); records the source file of every leaf b sets
function _merge!(a::AbstractDict, b::AbstractDict, src::String, prov::Dict{String,String}, p = "")
    for (k, v) in b
        kk = isempty(p) ? String(k) : p * "." * String(k)
        if v isa AbstractDict && get(a, k, nothing) isa AbstractDict
            _merge!(a[k], v, src, prov, kk)
        else
            a[k] = deepcopy(v)
            for fk in keys(v isa AbstractDict ? _flat(v, kk) : Dict(kk => v))
                prov[fk] = src
            end
        end
    end
    a
end

_rel(f) = replace(relpath(f, CONFIG_REPO_ROOT), "\\" => "/")

function _check_tables(d, file, allowed)
    for k in keys(d)
        k in allowed || error("config: $(_rel(file)) may only contain " *
                              join(("[" * a * "]" for a in allowed if a != "include"), ", ") *
                              " — found [$k]")
    end
end

# A scenario/overlay file plus everything it includes (includes first).
function _layer_files(file, seen = String[])
    isfile(file) || error("config: file not found: $(_rel(file))")
    file in seen && error("config: include cycle at $(_rel(file))")
    push!(seen, file)
    d = TOML.parsefile(file)
    out = String[]
    for inc in get(d, "include", String[])
        append!(out, _layer_files(normpath(joinpath(dirname(file), inc)), seen))
    end
    push!(out, file)
    out
end

"""
    load_config(; path, scenario, overlays) -> Dict

Merged configuration in the legacy section layout.  `cfg["_meta"]` holds the
layer files, the scenario name and the source file of every value that a
scenario or overlay file set.
"""
function load_config(; path::AbstractString = get(ENV, "SPAIN_CONFIG",
                                                   joinpath(CONFIG_REPO_ROOT, "config", "run.toml")),
                       scenario = nothing, overlays = nothing)
    path = isabspath(path) ? path : joinpath(CONFIG_REPO_ROOT, path)
    if !isfile(path)
        from_env = haskey(ENV, "SPAIN_CONFIG")
        error("config: run file not found: $path" * (from_env ?
              "\n  It comes from the environment variable SPAIN_CONFIG=$(ENV["SPAIN_CONFIG"])." *
              "\n  Clear it (PowerShell: Remove-Item Env:SPAIN_CONFIG; bash: unset SPAIN_CONFIG)" *
              " to use config/run.toml." : ""))
    end
    from_env = haskey(ENV, "SPAIN_CONFIG") &&
               normpath(path) == normpath(isabspath(ENV["SPAIN_CONFIG"]) ? ENV["SPAIN_CONFIG"] :
                                          joinpath(CONFIG_REPO_ROOT, ENV["SPAIN_CONFIG"]))
    from_env && println("Config file    : $path  (from SPAIN_CONFIG)")
    raw  = TOML.parsefile(path)
    if !haskey(raw, "run")                       # legacy full config: as-is
        raw["_meta"] = Dict{String,Any}("layers" => [_rel(path)], "legacy" => true,
                                        "provenance" => Dict{String,String}())
        return raw
    end
    cdir = dirname(path)
    run  = raw["run"]
    scen = something(scenario, get(ENV, "SPAIN_SCENARIO", ""), "") |> String
    isempty(scen) && (scen = String(get(run, "scenario", "2024")))
    ovl  = String[String(o) for o in something(overlays, get(run, "overlays", String[]))]
    env_ovl = strip(get(ENV, "SPAIN_OVERLAY", ""))
    isempty(env_ovl) || append!(ovl, strip.(split(env_ovl, ",")))
    resolve(f) = isabspath(f) ? f : (isfile(joinpath(CONFIG_REPO_ROOT, f)) ?
                                     joinpath(CONFIG_REPO_ROOT, f) : joinpath(cdir, f))

    layers = Tuple{String,Vector{String}}[
        (path, ["run", "scenario", "shared"]),
        (joinpath(cdir, String(get(run, "sddp_file",   "sddp.toml"))),   ["sddp"]),
        (joinpath(cdir, String(get(run, "market_file", "market.toml"))), ["market"])]
    scen_file = joinpath(cdir, "scenarios", scen * ".toml")
    isfile(scen_file) || error("config: no scenario file $(_rel(scen_file)) for scenario \"$scen\"")
    any_tables = ["scenario", "shared", "sddp", "market", "include"]
    for f in _layer_files(scen_file); push!(layers, (f, any_tables)); end
    for o in ovl, f in _layer_files(resolve(o)); push!(layers, (f, any_tables)); end

    merged = Dict{String,Any}()
    prov   = Dict{String,String}()
    for (i, (f, allowed)) in enumerate(layers)
        d = i == 1 ? raw : TOML.parsefile(f)
        _check_tables(d, f, allowed)
        d = Dict{String,Any}(k => v for (k, v) in d if !(k in ("run", "include")))
        _merge!(merged, d, _rel(f), prov)
    end

    # ── translate to the legacy layout ──
    cfg = Dict{String,Any}()
    cfg["scenario"] = deepcopy(get(merged, "scenario", Dict{String,Any}()))
    cfg["scenario"]["label"] = scen
    cfg["midterm4"] = deepcopy(get(merged, "sddp", Dict{String,Any}()))
    mk = get(merged, "market", Dict{String,Any}())
    for k in keys(mk)
        k in MARKET_SECTIONS || error("config: unknown market section [market.$k]")
    end
    for s in MARKET_SECTIONS
        cfg[s] = deepcopy(get(mk, s, Dict{String,Any}()))
    end
    # model-side twins of shared values must not be set directly
    for (_, targets) in SHARED_TARGETS, t in targets
        _getpath(cfg, t) === nothing ||
            error("config: \"$t\" is a shared value — set it under [shared] " *
                  "(run.toml or a scenario file), not in the SDDP/market files")
    end
    sh = get(merged, "shared", Dict{String,Any}())
    for (src, targets) in SHARED_TARGETS
        v = _getpath(sh, src)
        v === nothing && continue
        for t in targets; _setpath!(cfg, t, v); end
    end
    known = Set(keys(SHARED_TARGETS))
    for k in keys(_flat(sh))
        any(s -> k == s || startswith(k, s * "."), known) ||
            error("config: unknown shared key [shared].$k")
    end

    cfg["_meta"] = Dict{String,Any}(
        "layers"     => [_rel(f) for (f, _) in layers],
        "scenario"   => scen,
        "legacy"     => false,
        "provenance" => prov)
    cfg
end

"""Print the settings that most often go wrong, with the file that set them."""
function print_config_summary(cfg; io = stdout)
    m = cfg["_meta"]
    src(k) = (s = get(m["provenance"], k, ""); isempty(s) ? "" : "   ← " * s)
    println(io, "Config layers  : ", join(m["layers"], " → "))
    mt = get(cfg, "midterm4", Dict()); rs = get(mt, "reservoir", Dict())
    f0 = get(rs, "fill0", Dict()); vf = get(rs, "vmin_frac", Dict())
    @printf(io, "  scenario      : %s\n", get(cfg["scenario"], "label", "?"))
    @printf(io, "  N-1 factor    : %s%s\n", _getpath(cfg, "network.line_rating_factor"),
            src("shared.line_rating_factor"))
    @printf(io, "  SDDP          : ≤ %s iterations (stall stop: %s), solver %s, end_penalty %s\n",
            get(mt, "iterations", "?"),
            get(mt, "stall_iterations", 0) > 0 ?
                "$(mt["stall_iterations"]) it. within $(get(mt, "stall_tol", 1e-5))" : "off",
            get(mt, "solver", "?"), get(mt, "end_penalty", "?"))
    @printf(io, "  initial fill  : %s\n",
            join(["$k $(f0[k])" for k in sort(collect(keys(f0)))], ", "))
    @printf(io, "  min volume    : %s, penalty %s\n",
            join(["$k $(vf[k])" for k in sort(collect(keys(vf)))], ", "),
            get(rs, "vmin_penalty", "off"))
    ov = [(k, v) for (k, v) in m["provenance"]
          if !(v in m["layers"][1:min(3, end)])]
    if !isempty(ov)
        println(io, "  set by scenario/overlay files:")
        for (k, v) in sort(ov)
            println(io, "    ", rpad(k, 48), " ← ", v)
        end
    end
end

"""Write the merged configuration (legacy layout) with its layer list and provenance."""
function write_effective_config(cfg, file)
    mkpath(dirname(file))
    m = cfg["_meta"]
    open(file, "w") do io
        println(io, "# Effective configuration (generated — do not edit)")
        println(io, "# layers: ", join(m["layers"], " → "))
        for (k, v) in sort(collect(m["provenance"]))
            v in m["layers"][1:min(3, end)] && continue
            println(io, "#   ", rpad(k, 48), " ← ", v)
        end
        TOML.print(io, Dict(k => v for (k, v) in cfg if k != "_meta"))
    end
    file
end
