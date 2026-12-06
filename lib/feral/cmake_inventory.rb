module Feral
  # Static source inventory, not an evaluated CMake dependency graph.
  class CMakeInventory
    Entry = Struct.new(:kind, :name, :arguments, :source, :nested, keyword_init: true)
    COMMANDS = {
      "fetchcontent_declare" => :fetch, "fetchcontent_makeavailable" => :populate,
      "fetchcontent_populate" => :populate, "find_package" => :package,
      "find_library" => :library_search, "pkg_check_modules" => :pkg_config,
      "pkg_search_module" => :pkg_config, "externalproject_add" => :external,
      "cpmaddpackage" => :cpm, "cpmfindpackage" => :cpm,
      "add_library" => :library, "add_executable" => :executable,
      "target_link_libraries" => :link, "link_libraries" => :directory_link,
      "include" => :include, "add_subdirectory" => :subdirectory,
      "project" => :project
    }.freeze
    attr_reader :entries, :errors, :files

    def initialize(root)
      @root = File.realpath(root)
      @entries, @errors, @files = [], [], []
      visit(File.join(@root, "CMakeLists.txt"), @root)
    end

    def dependencies
      entries.select { |entry| %i[fetch package library_search pkg_config external cpm populate].include?(entry.kind) }
    end

    def targets
      entries.select { |entry| %i[library executable].include?(entry.kind) }
    end

    def links
      entries.select { |entry| %i[link directory_link].include?(entry.kind) }
    end

    private

    def visit(path, source_dir)
      return unless File.file?(path)
      real = File.realpath(path)
      return unless real.start_with?(@root + File::SEPARATOR)
      key = [real, source_dir]
      return if @visited&.include?(key)
      (@visited ||= []) << key
      @files << relative(real) unless @files.include?(relative(real))
      document = CMake::AST.parse_file(real)
      document.commands.each do |command|
        kind = COMMANDS[command.name.downcase]
        next unless kind
        args = command.arguments.map(&:raw)
        next if args.empty?
        entry = Entry.new(kind: kind, name: args.first, arguments: args.drop(1).freeze,
                          source: relative(real), nested: !document.nodes.include?(command)).freeze
        @entries << entry
        follow(kind, args.first, real, source_dir)
      end
    rescue SystemCallError, CMake::AST::ParseError, CMake::AST::EditError => error
      @errors << "#{relative(path)}: #{error.message}"
    end

    def follow(kind, raw, file, source_dir)
      return unless %i[include subdirectory].include?(kind)
      value = raw.delete_prefix('"').delete_suffix('"')
      # Resolve only literal local paths; never expand variables or run CMake.
      return unless value.match?(/\A[A-Za-z0-9_.\/-]+\z/) && !Pathname.new(value).absolute?
      if kind == :subdirectory
        dir = File.expand_path(value, source_dir)
        return if dir == source_dir || !dir.start_with?(@root + File::SEPARATOR)
        visit(File.join(dir, "CMakeLists.txt"), dir)
      else
        candidates = [source_dir, File.dirname(file)].uniq.flat_map do |base|
          [File.expand_path(value, base), File.expand_path("#{value}.cmake", base)]
        end
        candidate = candidates.find { |p| File.file?(p) }
        visit(candidate, source_dir) if candidate
      end
    end

    def relative(path)
      path.delete_prefix(@root + File::SEPARATOR)
    end
  end
end
