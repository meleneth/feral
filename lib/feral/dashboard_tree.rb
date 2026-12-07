require "set"

module Feral
  # Lazy occurrence tree: the same target can appear on multiple paths.
  # Expansion state belongs to the path, not the target identity.
  class DashboardTree
    class Node
      attr_reader :label, :info, :details, :action, :topology

      def initialize(label:, info: [], details: [], children: nil, action: nil, topology: nil)
        @label, @info, @details, @children, @action, @topology = label, info, details, children, action, topology
      end

      def branch? = !@children.nil?
      def children = @children ? (@children.respond_to?(:call) ? @children.call : @children) : []
    end

    Row = Struct.new(:node, :key, :path, :depth, :expanded, keyword_init: true) do
      def label
        marker = node.branch? ? (expanded ? "- " : "+ ") : (node.action ? "* " : "  ")
        "#{'  ' * depth}#{marker}#{node.label}"
      end
    end

    attr_reader :roots

    def initialize(roots = [])
      @roots = roots
      @expanded = Set.new
    end

    def expanded?(row) = @expanded.include?(row.key)
    def expand(row)
      @expanded.add(row.key) if row.node.branch?
    end
    def collapse(row) = @expanded.delete(row.key)

    def replace_root(index, node)
      roots[index] = node
      @expanded.delete_if { |key| key.first == index }
    end

    def visible
      rows = []
      stack = roots.each_with_index.map { |node, index| [node, [index], []] }.reverse
      until stack.empty?
        node, key, ancestors = stack.pop
        path = ancestors + [node]
        row = Row.new(node: node, key: key, path: path, depth: ancestors.size, expanded: @expanded.include?(key))
        rows << row
        next unless row.expanded
        node.children.each_with_index.to_a.reverse_each do |child, index|
          stack << [child, key + [index], path]
        end
      end
      rows
    end

    def self.evaluated(configuration)
      targets = configuration.targets.to_h { |target| [target.id, target] }
      reverse = Hash.new { |hash, key| hash[key] = [] }
      targets.each_value { |target| target.dependency_ids.each { |id| reverse[id] << target.id } }
      build = nil
      build = lambda do |id, ancestors|
        target = targets[id]
        next Node.new(label: id, info: ["Dependency ID absent from evaluated configuration"]) unless target
        if ancestors.include?(id)
          next Node.new(label: "#{target.name} [cycle]", info: ["Cycle in evaluated target dependencies", "ID: #{id}"])
        end
        dependencies = target.dependency_ids
        sources = target.sources
        artifacts = target.artifacts
        children = []
        unless dependencies.empty?
          children << Node.new(label: "Dependencies (#{dependencies.size})", children: -> {
            dependencies.map { |dependency| build.call(dependency, ancestors + [id]) }
          })
        end
        dependents = reverse[id].uniq
        unless dependents.empty?
          children << Node.new(label: "Used by (#{dependents.size})", children: -> {
            dependents.map { |dependent| build.call(dependent, ancestors + [id]) }
          })
        end
        {"Sources"=>sources, "Artifacts"=>artifacts}.each do |label, items|
          next if items.empty?
          children << Node.new(label: "#{label} (#{items.size})", details: items.map(&:to_s), children: -> {
            items.map { |item| Node.new(label: item.to_s, info: [label, item.to_s]) }
          })
        end
        Node.new(label: target.name, info: ["Evaluated CMake target", "Type: #{target.type}", "ID: #{id}",
          "Dependencies: #{dependencies.size}", "Used by: #{dependents.size}", "Sources: #{sources.size}", "Artifacts: #{artifacts.size}"],
          details: ["Sources:", *sources.map(&:to_s), "Artifacts:", *artifacts.map(&:to_s)],
          topology: {kind: "Evaluated build dependencies", incoming: dependents.map { |key| targets.fetch(key).name },
            outgoing: dependencies.map { |key| targets[key]&.name || "#{key} [unresolved]" }},
          children: children.empty? ? nil : children)
      end
      Node.new(label: "Evaluated targets", info: ["Configuration: #{configuration.name}", "#{targets.size} targets",
        "Dependency edges come from the CMake File API; not necessarily link edges."],
        children: -> { targets.values.sort_by { |target| [target.name, target.id] }.map { |target| build.call(target.id, []) } })
    end

    LINK_KEYWORDS = %w[PRIVATE PUBLIC INTERFACE LINK_PRIVATE LINK_PUBLIC LINK_INTERFACE_LIBRARIES debug optimized general].freeze

    def self.cmake(inventory)
      targets = inventory.targets.group_by(&:name)
      links = inventory.links.select { |entry| entry.kind == :link }.group_by(&:name)
      build_target = nil
      build_target = lambda do |name, ancestors|
        if ancestors.include?(name)
          next Node.new(label: "#{name} [cycle]", info: ["Cycle in static declarations", (ancestors + [name]).join(" -> ")])
        end
        declarations = targets.fetch(name, [])
        edges = links.fetch(name, [])
        info = ["Static CMake declarations (not evaluated)", *declarations.map { |entry| "#{entry.kind}: #{entry.source}" }]
        details = declarations.flat_map { |entry| [entry.source, *entry.arguments] }
        details += edges.flat_map { |entry| ["Links: #{entry.source}", *entry.arguments] }
        children = unless edges.empty?
          lambda do
            edges.flat_map do |entry|
              entry.arguments.reject { |arg| LINK_KEYWORDS.include?(arg) }.map do |arg|
                if targets.key?(arg)
                  build_target.call(arg, ancestors + [name])
                else
                  Node.new(label: arg, info: ["Unresolved static link item", "Source: #{entry.source}", "May be external, conditional or a generator expression."])
                end
              end
            end
          end
        end
        Node.new(label: name, info: info, details: details, children: children,
          topology: {kind: "Static link declarations", incoming: links.keys.select { |key| links[key].any? { |entry| entry.arguments.include?(name) } },
            outgoing: edges.flat_map(&:arguments).reject { |arg| LINK_KEYWORDS.include?(arg) }.uniq})
      end
      target_root = Node.new(label: "Targets", info: ["#{targets.size} distinct declared names", *inventory.errors],
        details: ["Expand targets to follow declared link paths. Cycles terminate explicitly."],
        children: -> { targets.keys.sort.map { |name| build_target.call(name, []) } })
      groups = {"Dependencies"=>inventory.dependencies, "Links"=>inventory.links,
                "CMake files"=>inventory.entries}
      [target_root, *groups.map do |label, entries|
        grouped = entries.group_by { |entry| label == "CMake files" ? entry.source : entry.kind.to_s }
        Node.new(label: label, info: ["#{entries.size} declarations"], children: -> {
          grouped.sort_by(&:first).map do |group, items|
            Node.new(label: group, info: ["#{items.size} declarations"], children: -> {
              items.map do |entry|
                Node.new(label: entry.name, info: ["Kind: #{entry.kind}", "Source: #{entry.source}", "Nested: #{entry.nested}"],
                  details: entry.arguments)
              end
            })
          end
        })
      end]
    end
  end
end
