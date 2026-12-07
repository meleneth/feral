module Feral
  # Exact Lospec500 palette, in canonical order. Source:
  # https://lospec.com/palette-list/lospec500
  # Matches fairlanes/src/fl/presentation/palette.hpp.
  module DashboardTheme
    PALETTE = %w[
      10121c 2c1e31 6b2643 ac2847 ec273f 94493a de5d3a
      e98537 f3a833 4d3533 6e4c30 a26d3f ce9248 dab163
      e8d282 f7f3b7 1e4044 006554 26854c 5ab552 9de64e
      008b8b 62a477 a6cb96 d3eed3 3e3b65 3859b3 3388de
      36c5f4 6dead6 5e5b8c 8c78a5 b0a7b8 deceed 9a4d76
      c878af cc99ff fa6e79 ffa2ac ffd1d5 f6e8e0 ffffff
    ].map(&:freeze).freeze
    ROLES = {
      background: 0, panel: 1, selection: 25, border: 30,
      text: 40, muted: 32, title: 8, focus: 8, secondary: 27,
      good: 20, warning: 8, error: 4, console: 0
    }.freeze

    def self.enabled?(out, env: ENV)
      out.tty? && !env.key?("NO_COLOR") && env["TERM"] != "dumb"
    end

    def self.rgb(role)
      PALETTE.fetch(ROLES.fetch(role)).scan(/../).map { |part| part.to_i(16) }
    end

    def self.pen(foreground: :text, background: :background)
      "\e[38;2;#{rgb(foreground).join(';')};48;2;#{rgb(background).join(';')}m"
    end

    def self.paint(value, out:, foreground: :text, background: :background)
      return value unless enabled?(out)
      "#{pen(foreground: foreground, background: background)}#{value}#{pen}"
    end
  end
end
