# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Themed `text/html` rendering of a `Minuit` object (Jupyter / Pluto /
# VS Code / GitHub notebook output).
#
# Isolation from upstream
# ───────────────────────
# This file is the whole design. Upstream code is touched in one line each:
#   * src/minuit.jl     — upstream's HTML `show` is renamed `_show_html_upstream`
#   * src/NativeMinuit.jl — `include("display_theme.jl")`
#   * test/runtests.jl  — upstream tests run with `FANCY_DISPLAY[] = false`
# `FANCY_DISPLAY[] = false` switches back to upstream's renderer at runtime.
# The text/plain display is upstream's, unchanged.
#
# Design constraints
# ──────────────────
# • Inline styles only: no <style> block and no JavaScript. GitHub's notebook
#   viewer strips both, and some Pluto / JupyterLab set-ups sandbox scripts.
# • Theme-neutral: every colour is a semi-transparent tint, a mid-tone
#   foreground, or `inherit`, so the same markup stays legible on light AND dark
#   notebook themes (the dark-theme contrast issue fixed in `_warn_code_chip`
#   motivated this).
# • Palette: status colours follow GitHub Primer's functional roles
#   (success / attention / danger), which the original display already used;
#   the correlation heatmap uses the ColorBrewer RdBu diverging scheme
#   (blue = negative, red = positive), as iminuit does.
# • Host theme colours: VS Code defines its theme colours as CSS variables
#   (`--vscode-*`) in notebook output, so every status colour, the muted label
#   colour and the font are written as `var(--vscode-…, fallback)`. In VS Code
#   the display therefore uses the active theme's own (dark-tuned) colours; in
#   every other host the variable is undefined and the fallback applies.
# • Eye comfort on dark themes: tints are low-alpha, and the heatmap colours
#   the digits rather than filling cells with bright saturated blocks;
#   emphasis uses weight 600 rather than 700.
# • Tables follow the booktabs convention of physics papers: a top rule, a rule
#   under the header and a bottom rule, faint row separators, no fill.
# • Hierarchy: the header leads with the verdict a fitter checks first (valid
#   minimum? χ²/ndf?), then FCN/EDM/NFCN; the individual checks sit below it
#   in the muted colour, and only failing checks take a status colour.
#
# Everything here only *formats* data computed by `display.jl` / `minuit.jl`
# helpers (`_param_row_data`, `_validity_checks`, `_at_limit_indices`, …).

# `var(--vscode-name, fallback)` — VS Code theme colour, else the fallback.
_vsc(name, fallback) = string("var(--vscode-", name, ",", fallback, ")")

# A background tint of `fg` at `pct`%: an rgba fallback first, then a
# `color-mix` that follows the host theme colour (browsers keep the last
# declaration they understand).
_tint(fg::AbstractString, rgb::NTuple{3,Int}, pct::Integer) =
    string("background:rgba(", rgb[1], ",", rgb[2], ",", rgb[3], ",", pct / 100, ");",
           "background:color-mix(in srgb,", fg, " ", pct, "%,transparent);")

# VS Code's `charts.*` colours are the theme's data-visualisation palette —
# softer than `errorForeground` & co., which some themes set to a harsh red.
const _TH_OK   = _vsc("charts-green", "#2da44e")
const _TH_WARN = _vsc("charts-yellow", "#bf8700")
const _TH_BAD  = _vsc("charts-red", "#e5534b")

const _TH = (
    font    = _vsc("editor-font-family",
                   "ui-monospace,SFMono-Regular,Menlo,Consolas,'DejaVu Sans Mono',monospace"),
    muted   = _vsc("descriptionForeground", "#8a8f98"),
    # booktabs-style rules: `head_rule` for the top / header / bottom rules,
    # `rule` for the faint separators between body rows.
    rule    = "rgba(128,128,128,0.12)",
    head_rule = "rgba(128,128,128,0.45)",
    ok      = _TH_OK,
    warn    = _TH_WARN, warn_bg = _tint(_TH_WARN, (212, 167, 44), 13),
    bad     = _TH_BAD,
    neutral = "inherit",
    # Correlation heatmap: the theme's chart red / blue (fallback: ColorBrewer
    # RdBu #d6604d / #4393c3). Cells get only a faint tint; the colour is
    # carried by the digits, so strong correlations never become bright blocks.
    corr_pos = (_vsc("charts-red", "#d6604d"), (214, 96, 77)),
    corr_neg = (_vsc("charts-blue", "#4393c3"), (67, 147, 195)),
)

# `:unavailable` / `:info` checks (not computed) use the muted colour.
_th_fg(kind::Symbol) = kind === :ok ? _TH.ok : kind === :warn ? _TH.warn :
                       kind === :bad ? _TH.bad : _TH.muted
_th_dim(s) = string("""<span style="color:""", _TH.muted, """;opacity:0.75">""", s, "</span>")

# Which limit (`:lower` / `:upper`) a near-limit best-fit value sits at.
function _th_near_side(p, v::Real)
    if has_lower_limit(p) && has_upper_limit(p)
        return (v - p.lower) < (p.upper - v) ? :lower : :upper
    end
    return has_upper_limit(p) ? :upper : :lower
end

# ── header ───────────────────────────────────────────────────────────────────
# Line 1: title, verdict, χ²/ndf (or FCN), p, EDM, NFCN.
# Line 2 (muted): the remaining checks. Before the fit only the title and a muted hint are shown.

const _TH_ROW = "display:flex;flex-wrap:wrap;align-items:baseline;gap:0.15em 1.2em;"

_th_muted(s) = string("<span style=\"color:", _TH.muted, "\">", s, "</span>")

function _th_header(io::IO, m::Minuit, fitted::Bool)
    print(io, "<div style=\"", _TH_ROW, "margin-bottom:0.15em\">")
    print(io, """<span style="font-weight:650;font-size:1.08em">NativeMinuit.Minuit</span>""")
    if !fitted
        print(io, _th_muted("not yet minimized. Call <code style=\"background:transparent;" *
                            "color:inherit;padding:0\">migrad!(m)</code>. " *
                            "± denotes the initial step size."), "</div>")
        return
    end
    valid = m.is_valid
    print(io, "<span style=\"font-weight:650;color:", valid ? _TH.ok : _TH.bad, "\">",
          valid ? "✓ Valid minimum" : "✗ Invalid minimum", "</span>")
    # When a χ² is available it *is* the FCN value (`_chi2_summary`), so FCN is
    # not repeated next to it.
    chi = _chi2_summary(m)
    stats = Tuple{String,String}[]
    if chi !== nothing
        print(io, "<span style=\"white-space:nowrap\">χ²/ndf = ",
              @sprintf("%.6g / %d", chi.chi2, chi.ndf), " = <span style=\"font-weight:650\">",
              @sprintf("%.3g", chi.ratio), "</span></span>")
        push!(stats, ("p", @sprintf("%.3g", chi.p)))
    else
        push!(stats, ("FCN", @sprintf("%.6g", m.fval)))
    end
    push!(stats, ("EDM", _format_edm(m)), ("NFCN", string(m.nfcn)))
    for (k, v) in stats
        print(io, "<span style=\"white-space:nowrap\">", _th_muted(k), " ", v, "</span>")
    end
    print(io, "</div>")
end

# ── validity checklist (second header line) ─────────────────────────────────

function _th_checklist(io::IO, m::Minuit)
    print(io, "<div style=\"", _TH_ROW, "font-size:0.92em;margin-bottom:0.5em\">")
    for c in _validity_checks(m)
        c.label == "Valid minimum" && continue   # already the header verdict
        ok = c.status in (:ok, :unavailable, :info)
        print(io, "<span style=\"white-space:nowrap;", ok ? string("color:", _TH.muted) :
                  string("font-weight:600;color:", _th_fg(c.status)), "\">",
              "<span style=\"color:", _th_fg(c.status), "\">", _check_glyph(c.status),
              "</span> ", _html_escape(c.label), "</span>")
    end
    print(io, "</div>")
end

# ── parameter table ──────────────────────────────────────────────────────────

const _TH_TABLE = "border-collapse:collapse;margin:0.15em 0;background:transparent;"

# Body cells get a faint separator; the last row closes the table with the
# full-strength bottom rule.
_th_rule(last::Bool) = last ? string("border-bottom:1.5px solid ", _TH.head_rule, ";") :
                              string("border-bottom:1px solid ", _TH.rule, ";")

# Header cells: top rule + rule under the header.
const _TH_HEAD = string("background:transparent;font-weight:600;border-top:1.5px solid ",
                        _TH.head_rule, ";border-bottom:1px solid ", _TH.head_rule, ";")

function _th_cell(io::IO, content, extra::AbstractString = ""; tag = "td", last = false,
                  rule = true)
    print(io, "<", tag, " style=\"padding:4px 11px;white-space:nowrap;",
          rule ? _th_rule(last) : "", extra, "\">", content, "</", tag, ">")
end

function _th_param_table(io::IO, m::Minuit, fitted::Bool)
    ps = m.params
    np = n_pars(ps)
    has_minos = !isempty(m.minos_errors)
    near = fitted ? Set(_at_limit_indices(m)) : Set{Int}()
    headers = has_minos ?
        ["#", "Name", "Value", "Hesse", "MINOS", "Limit −", "Limit +", "Fixed"] :
        ["#", "Name", "Value", "Limit −", "Limit +", "Fixed"]
    numeric = Set(has_minos ? (3, 4, 5, 6, 7) : (3, 4, 5))

    _open_html_table_scroll(io, "Parameters")
    print(io, "<table style=\"", _TABLE_STYLE_GUARD, _TH_TABLE, "\"><thead><tr>")
    for (k, h) in enumerate(headers)
        _th_cell(io, h, _TH_HEAD * (k in numeric ? "text-align:right;" : "text-align:left;");
                 tag = "th", rule = false)
    end
    print(io, "</tr></thead><tbody>")

    for i in 1:np
        r = _param_row_data(m, ps, i)
        p = ps.pars[i]
        at_limit = i in near
        side = at_limit ? _th_near_side(p, r.value) : :none
        print(io, "<tr style=\"", at_limit ? _TH.warn_bg : "", r.fixed ? "opacity:0.6;" : "", "\">")

        # Value / Hesse / MINOS cells. Their markup (± strings, <sup>/<sub>)
        # is built only from formatted numbers → emitted verbatim.
        vcells = if has_minos
            vc, hc, mc = _split_cells(r; mode = :html)
            [vc, hc, mc]
        elseif fitted
            [_value_cell(r; mode = :html)]
        else
            [_initial_value_cell(r)]   # value ± initial step, as configured
        end
        lim(x, s) = begin
            c = x === nothing ? _th_dim("—") : fitted ? _fmt_cell(x) : _fmt_initial_cell(x)
            side === s ? string("<span style=\"color:", _TH.warn, ";font-weight:600\">", c,
                                "</span>") : c
        end
        last = i == np
        num = "text-align:right;font-variant-numeric:tabular-nums;"
        _th_cell(io, _th_dim(string(r.idx)), num; last)
        _th_cell(io, _html_escape(r.name), "text-align:left;font-weight:600;" *
                 _HTML_NAME_WHITESPACE * ";" *
                 (at_limit ? string("color:", _TH.warn, ";") : ""); last)
        for (k, c) in enumerate(vcells)
            # The MINOS cell can carry a long "scan at limit (boundary
            # displacement …)" note: let that one wrap instead of widening
            # the whole table.
            wrap = k == 3 ? "white-space:normal;max-width:17em;" : ""
            _th_cell(io, c, num * wrap; last)
        end
        _th_cell(io, lim(r.limit_lo, :lower), num; last)
        _th_cell(io, lim(r.limit_hi, :upper), num; last)
        _th_cell(io, r.fixed ? _th_muted("fixed") : "", "text-align:left;"; last)
        print(io, "</tr>")
    end
    print(io, "</tbody></table></div>")
end

# Keep the table from inheriting a host's full-width / striped table CSS
# (JupyterLab and VS Code apply their own `table` rules to outputs).
const _TABLE_STYLE_GUARD = "width:auto;margin-left:0;"

# ── correlation heatmap (ColorBrewer RdBu, alpha ∝ |ρ|) ──────────────────────

# Cell style: tint at 4–20 % and digit colour mixed 25–100 % into the text
# colour, both growing with |ρ|. rgba fallback first, then `color-mix`.
function _th_corr_style(ρ::Float64, diag::Bool)
    (diag || !isfinite(ρ)) && return "opacity:0.45;"
    a = clamp(abs(ρ), 0.0, 1.0)
    col, (r, g, b) = ρ >= 0 ? _TH.corr_pos : _TH.corr_neg
    tint = round(Int, 4 + 16a)
    style = string(_tint(col, (r, g, b), tint),
                   "color:color-mix(in srgb,", col, " ", round(Int, 25 + 75a), "%,currentColor);")
    return a >= 0.9 ? style * "font-weight:600;" : style
end

function _th_heatmap(io::IO, m::Minuit)
    _has_current_covariance(m) || return
    C = matrix(m; correlation = true)
    (C === nothing || size(C, 1) < 2) && return
    names = _free_param_names(m)
    n = size(C, 1)
    print(io, """<div style="margin-top:0.75em">""",
          """<div style="font-weight:600;margin-bottom:0.25em">Correlation matrix</div>""")
    _open_html_table_scroll(io, "Correlation matrix")
    print(io, "<table style=\"", _TABLE_STYLE_GUARD, _TH_TABLE, "\"><tr>")
    hstyle = "background:transparent;font-weight:600;"
    _th_cell(io, "", _TH_HEAD; tag = "th", rule = false)
    for nm in names
        _th_cell(io, _html_escape(nm), _TH_HEAD * "text-align:center;"; tag = "th", rule = false)
    end
    print(io, "</tr>")
    for i in 1:n
        print(io, "<tr>")
        last = i == n
        _th_cell(io, _html_escape(names[i]), hstyle * "text-align:left;"; tag = "th", last)
        for j in 1:n
            ρ = C[i, j]
            _th_cell(io, _fmt_rho(ρ),
                     "text-align:right;font-variant-numeric:tabular-nums;" *
                     _th_corr_style(ρ, i == j); last)
        end
        print(io, "</tr>")
    end
    print(io, "</table></div></div>")
end

# ── warnings: one amber call-out box ─────────────────────────────────────────

function _th_limit_warnings(io::IO, m::Minuit)
    al = _at_limit_indices(m)
    isempty(al) && return
    ps = m.params
    print(io, """<div style="color:""", _TH.warn, """;margin-top:0.2em">""")
    for i in al
        p = ps.pars[i]
        side = _th_near_side(p, m.values[i]) === :lower ? "lower" : "upper"
        print(io, "⚠ Best-fit value for parameter ", _warn_code_chip(p.name),
              " is close to or at its ", side,
              " limit — Hesse/MINOS errors may be unreliable.<br>")
    end
    print(io, "</div>")
end

function _th_warnings(io::IO, m::Minuit)
    buf = IOBuffer()
    _th_limit_warnings(buf, m)
    _render_corr_warning_html(buf, m)
    _render_minos_limit_warning_html(buf, m)
    _render_minos_warning_html(buf, m)
    # Upstream's renderers each open their own light-theme box; drop that
    # opener (taken from upstream at runtime, so it follows upstream edits)
    # and put every message in the one themed call-out below.
    s = replace(String(take!(buf)), sprint(_open_html_warning) => "<div>")
    isempty(s) && return
    print(io, """<div style="margin-top:0.75em;padding:0.3em 0.9em 0.5em;""",
          "color:", _TH.warn, ";border-left:3px solid ", _TH.warn, ";", _TH.warn_bg,
          "\">", s, "</div>")
end

# ── entry point used by `Base.show(io, ::MIME"text/html", ::Minuit)` ─────────

function _render_minuit_html(io::IO, m::Minuit)
    fitted = m.fmin !== nothing
    print(io, "<div style=\"font-family:", _TH.font, ";font-size:0.9em;line-height:1.5;",
          "max-width:100%;overflow-x:auto;margin:0.2em 0\">")
    _th_header(io, m, fitted)
    fitted && _th_checklist(io, m)
    _th_param_table(io, m, fitted)
    if fitted
        _th_heatmap(io, m)
        _th_warnings(io, m)
    end
    print(io, "</div>")
end

# ── `show` hook and runtime switch ───────────────────────────────────────────

"""
    NativeMinuit.FANCY_DISPLAY[] = false

Switch the notebook (`text/html`) display of `Minuit` back to upstream's
renderer; `true` (the default) uses the themed one in `display_theme.jl`.
"""
const FANCY_DISPLAY = Ref(true)

Base.show(io::IO, mime::MIME"text/html", m::Minuit) =
    FANCY_DISPLAY[] ? _render_minuit_html(io, m) : _show_html_upstream(io, mime, m)
