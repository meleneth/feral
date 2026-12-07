require_relative "dashboard_visuals"

module Feral
  # Each page owns its tree, selection, focus and scroll offsets.
  module DashboardPages
    class Page
      attr_reader :title, :tree, :navigation, :evaluation_index, :visual_title
      def initialize(title, roots, navigation:, visual_title:, evaluation_index: nil, &renderer)
        @title, @tree, @navigation = title, DashboardTree.new(roots), navigation.new
        @evaluation_index, @visual_title, @renderer = evaluation_index, visual_title, renderer
      end
      def visualize(row, width: 60)
        @renderer ? @renderer.call(row, width) : row.node.details
      end
    end

    def self.partition(roots, evaluation_index:, navigation:, navigate: nil)
      overview = roots.select { |n| n.label == "Overview" || n.label == "Build layout" }
      profiles = roots.select { |n| n.label.start_with?("Build profiles") }
      capabilities = roots.select { |n| n.label.start_with?("Capabilities") || n.label == "Capability inspection error" }
      actions = roots.select { |n| %w[Refresh\ project Quit].include?(n.label) }
      native = roots - overview - profiles - capabilities - actions
      node = DashboardTree::Node
      if navigate
        overview += [["Native explorer", 1, "Inspect declared and evaluated target relationships"], ["Build profiles", 2, "Compare and activate configurations"], ["Quality & capabilities", 3, "Inspect engineering capability status"], ["Actions", 4, "Run Feral commands"]].map do |label, index, description|
          node.new(label: label, info: [description, "Enter to open screen"], details: [description], action: -> { navigate.call(index) })
        end
      end
      [
        Page.new("Home", overview, navigation: navigation, visual_title: "Project summary") do |row, width|
          DashboardVisuals.home(overview.first, profiles, capabilities, row.node, width)
        end,
        Page.new("Native", native.empty? ? [node.new(label: "No native inventory")] : native,
          navigation: navigation, visual_title: "Dependency topology",
          evaluation_index: evaluation_index && native.index(roots[evaluation_index])) do |row, width|
          current = row.node
          next DashboardVisuals.topology(current, width) if current.topology
          if current.branch?
            children = current.children
            [current.label, *children.map.with_index { |child, i| "#{i == children.size - 1 ? '└─' : '├─'} #{child.label}" }, "", *current.details]
          else
            current.details
          end
        end,
        Page.new("Profiles", profiles, navigation: navigation, visual_title: "Configuration matrix") do |row, width|
          DashboardVisuals.profiles(profiles.flat_map(&:children), row.node, width)
        end,
        Page.new("Quality", capabilities.empty? ? [node.new(label: "No capabilities")] : capabilities,
          navigation: navigation, visual_title: "Capability distribution") do |row, width|
          root = capabilities.first
          bars = root ? root.info.filter_map do |line|
            match = /\A(.+): (\d+)\z/.match(line)
            [match[1], match[2].to_i] if match
          end : []
          DashboardVisuals.distribution(bars, row.node.details, width)
        end,
        Page.new("Actions", actions, navigation: navigation, visual_title: "Command guide") do |_row|
          ["\u0060 opens the Feral console", "c configures CMake (confirmation required)", "r reloads project metadata", "q exits", "1-5 switch screens"]
        end
      ]
    end
  end
end
