module Feral
  # Screen-owned, width-aware visualizations. No terminal escapes or RGB
  # values: the compositor retains ownership of terminal pens and clipping.
  module DashboardVisuals
    def self.clip(value, width)
      value = value.to_s
      value.size > width ? value[0, width - 1] + "~" : value
    end

    def self.home(overview, profiles, capabilities, selected, width)
      rows = ["PROJECT AT A GLANCE", "─" * width]
      rows.concat(overview.info.grep(/^(Language|Configuration|Git|Dockerfile|\.gitlab-ci)/))
      rows << ""
      rows << "ENGINEERING"
      rows << "─" * width
      rows << "#{profiles.sum { |profile| profile.children.size }} build profiles"
      rows.concat(capabilities.flat_map(&:info))
      rows << ""
      rows << "NATIVE INVENTORY"
      rows << "─" * width
      rows.concat(overview.details.take_while { |line| !line.empty? })
      unless selected.equal?(overview)
        rows.concat(["", "SELECTED / #{selected.label}", *selected.details])
      end
      rows
    end

    def self.topology(node, width)
      graph = node.topology
      incoming, outgoing = graph.values_at(:incoming, :outgoing)
      # Stack the two directions so long target names have room even on
      # narrow terminals. Arrow direction is relative to the selected target.
      box_width = [width, 42].min
      inner = box_width - 2
      lines = [graph.fetch(:kind), "", "Used by (#{incoming.size})"]
      lines.concat(incoming.empty? ? ["  (none in this graph)"] : incoming.map { |name| "  " + clip(name, width - 2) })
      lines << "      │"
      lines << "      ▼"
      lines << "┌" + "─" * inner + "┐"
      lines << "│" + clip(node.label, inner).center(inner) + "│"
      lines << "└" + "─" * inner + "┘"
      lines << "      │"
      lines << "      ▼"
      lines << "Depends on (#{outgoing.size})"
      lines.concat(outgoing.empty? ? ["  (none in this graph)"] : outgoing.map { |name| "  " + clip(name, width - 2) })
      lines + ["", "Navigate the tree to follow either direction.", "", *node.details]
    end

    def self.profiles(nodes, selected, width)
      rows = ["PROFILE / PLATFORM / BUILD STATE", "─" * width]
      nodes.each do |node|
        name = node.label
        platform = node.details.find { |line| line.start_with?("Platform: ") }.to_s.delete_prefix("Platform: ")
        exists = node.details.include?("Build directory exists: yes")
        state = exists ? "directory present" : "not configured?"
        rows << clip("#{node.equal?(selected) ? '>' : ' '} #{name}", width)
        rows << clip("    #{platform} | #{state}", width)
      end
      rows + ["", "Selected configuration", "─" * width, *selected.details]
    end

    def self.distribution(counts, details, width)
      total = counts.sum { |_, count| count }
      return ["No capability status available", *details] if total.zero?
      bar_width = [width - 20, 1].max
      rows = ["#{total} inspected capabilities", "─" * width]
      counts.each do |name, count|
        fill = (count.to_f / total * bar_width).round
        fill = 1 if count.positive? && fill.zero?
        rows << "#{clip(name, 13).ljust(13)} #{'█' * fill}#{'░' * (bar_width - fill)} #{count}"
      end
      rows + ["", "Selected capability", "─" * width, *details]
    end
  end
end
