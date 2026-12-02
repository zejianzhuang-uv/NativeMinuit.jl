# SPDX-License-Identifier: LGPL-2.1-or-later
#
# fancy-display: tests for the themed HTML renderer in src/display_theme.jl.

using NativeMinuit, Test

@testset "themed HTML display (display_theme.jl)" begin
    _D = NativeMinuit
    old = _D.FANCY_DISPLAY[]
    _D.FANCY_DISPLAY[] = true
    try
        html(m) = sprint(show, MIME"text/html"(), m)
        fcn(p) = (p[1] - 1)^2 + (p[2] - 2)^2 + 0.9 * (p[1] - 1) * (p[2] - 2) + p[3]^2

        @testset "before the fit: parameter table, initial values" begin
            m = Minuit(fcn, [0.5, 1.0, 0.25]; names = ["a", "b", "c"],
                       limits = [(0.0, 10.0), nothing, nothing])
            m.fixed["c"] = true
            h = html(m)
            @test occursin("not yet minimized", h)
            @test occursin("migrad!(m)", h)
            @test occursin("0.5 ± 0.1", h)          # value ± initial step
            @test occursin("0.25", h)               # configured precision kept
            @test occursin("Limit −", h) && occursin("Fixed", h)
            @test occursin("fixed", h)
            @test !occursin("Correlation matrix", h)
            @test !occursin("Valid minimum", h)
            @test occursin("role=\"region\"", h)    # scrollable, labelled table
        end

        @testset "after the fit: verdict, χ²-free header, heatmap" begin
            m = Minuit(fcn, [0.5, 1.0, 0.0]; names = ["a", "b", "c"])
            migrad!(m); hesse!(m)
            h = html(m)
            @test occursin("✓ Valid minimum", h)
            @test occursin(_D._TH.ok, h)
            @test occursin("EDM", h) && occursin("NFCN", h)
            @test occursin("FCN", h)                # no χ² → FCN shown
            @test occursin("Correlation matrix", h)
            @test occursin("Covariance accurate", h)
            @test !occursin("<style", h) && !occursin("<script", h)
        end

        @testset "warnings merged into one themed box" begin
            m = Minuit(p -> (p[1] - 2)^2 + (p[2] + 0.5)^2, [1.0, 0.5];
                       names = ["x", "y"], limits = [nothing, (0.0, 5.0)])
            migrad!(m); hesse!(m)
            h = html(m)
            @test occursin("close to or at its lower limit", h)
            @test !occursin(sprint(_D._open_html_warning), h)   # upstream box removed
            @test occursin(_D._TH.warn, h)
        end

        @testset "heatmap colours, non-finite ρ" begin
            @test occursin("opacity", _D._th_corr_style(NaN, false))
            @test occursin("opacity", _D._th_corr_style(Inf, false))
            @test occursin("font-weight:600", _D._th_corr_style(-0.95, false))
        end

        @testset "names are escaped" begin
            m = Minuit(p -> sum(abs2, p), [1.0, 2.0]; names = ["<b>", "a&b"])
            h = html(m)
            @test occursin("&lt;b&gt;", h) && occursin("a&amp;b", h)
        end

        @testset "FANCY_DISPLAY switch" begin
            m = Minuit(fcn, [0.5, 1.0, 0.0]; names = ["a", "b", "c"])
            themed = html(m)
            _D.FANCY_DISPLAY[] = false
            plain = html(m)
            _D.FANCY_DISPLAY[] = true
            @test themed != plain
            @test plain == sprint(_D._show_html_upstream, MIME"text/html"(), m)
        end
    finally
        _D.FANCY_DISPLAY[] = old
    end
end
