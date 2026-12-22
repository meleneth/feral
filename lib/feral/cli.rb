module Feral
  class CLI
    COMMANDS = %w[status configure build test run clean check coverage format format-check lint package cross-build release].freeze
    GENERATORS = %w[library dependency link catch2 use codegen assets quality docker ci].freeze

    def self.run(argv, program: $PROGRAM_NAME, cwd: Dir.pwd, env: ENV, out: $stdout, err: $stderr)
      args = argv.dup
      bare = File.basename(program) == "feral_bare"
      if args.empty? && !bare
        require_relative "project_dashboard"
        context = Context::AmbientResolver.new(cwd: cwd, env: env).resolve("status", { project: Project.discover(cwd) })
        return ProjectDashboard.new(context, out: out).run
      end
      command = args.shift
      options = {}
      parser = OptionParser.new do |p|
        Project::LANGUAGES.each do |language|
          p.on("--#{language}") do
            raise Error, "choose exactly one project language" if options[:language]
            options[:language] = language
          end
        end
        p.on("--project PATH") { |v| options[:project] = v }
        p.on("--configuration NAME") { |v| options[:configuration] = v }
        p.on("--dry-run") { options[:dry_run] = true }
        p.on("--target NAME") { |v| options[:target] = v }
        p.on("--destination PATH") { |v| options[:destination] = v }
      end
      parser.parse!(args)
      if command == "module" && %w[status doctor].include?(args.first)
        operation = args.shift
        raise Error, "usage: module #{operation} [NAME] [--target TARGET]" unless args.length <= 1 &&
          (options.keys - [:project, :configuration, :target]).empty?
        raise Error, "--target requires a module name" if options[:target] && args.empty?
        resolver = bare ? Context::ExplicitResolver.new : Context::AmbientResolver.new(cwd: cwd, env: env)
        context = resolver.resolve("module", options)
        inspector = ModuleInspection.new(context.project)
        entries = args.empty? ? Modules.all.select { |entry| entry.languages.include?(context.project.language) } : [Modules.fetch(args.first)]
        results = entries.map { |entry| inspector.inspect(entry, target: options[:target]) }
        results.each do |result|
          out.puts "#{result.name}\t#{result.state}\t#{result.details.join('; ')}"
        end
        return operation == "doctor" && results.any? { |result| !%w[installed available].include?(result.state) } ? 1 : 0
      end
      if command == "modules" || command == "module"
        raise Error, "unexpected options" unless (options.keys - [:language]).empty?
        if command == "modules"
          raise Error, "usage: modules [--cpp|--ruby|--python|--vue]" unless args.empty?
          Modules.all.each do |entry|
            next if options[:language] && !entry.languages.include?(options[:language])
            out.puts "#{entry.name}\t#{entry.kind}\t#{entry.summary}"
          end
        else
          raise Error, "usage: module info NAME" unless args.length == 2 && args.first == "info" && options.empty?
          out.puts Modules.fetch(args.last).info
        end
        return 0
      end
      if command == "init"
        require_relative "adoption"
        raise Error, "init is unavailable in bare mode" if bare
        raise Error, "usage: init [--cpp|--ruby|--python|--vue] [--target NAME] [--dry-run]" unless args.empty? && (options.keys - [:language, :target, :dry_run]).empty?
        out.puts Adoption.new(cwd).run(language: options[:language], target: options[:target], dry_run: options[:dry_run])
        return 0
      end
      if command == "new"
        raise Error, "usage: new NAME [--destination PATH]" unless args.length == 1 && (options.keys - [:destination, :language]).empty?
        destination = options[:destination]
        if bare
          raise Error, "absolute --destination required in bare mode" unless destination && Pathname.new(destination).absolute?
        else
          destination = File.expand_path(destination || args.first, cwd)
        end
        out.puts Generator.new.create(args.first, destination, language: options.fetch(:language, "cpp"))
        return 0
      end
      resolver = bare ? Context::ExplicitResolver.new : Context::AmbientResolver.new(cwd: cwd, env: env)
      if command == "activate"
        raise Error, "activate is unavailable in bare mode" if bare
        raise Error, "usage: activate PROFILE" unless args.length == 1 && (options.keys - [:project]).empty?
        context = resolver.resolve(command, options.merge(configuration: args.first))
        GitRepository.new(context.project.root).assert_clean!
        context.project.activate(context.configuration)
        out.puts context.configuration
        return 0
      end
      if command == "docker" && !args.empty?
        operation = args.shift
        usage = "usage: docker stages | docker audit | docker base-image STAGE IMAGE | docker user STAGE IDENTITY"
        raise Error, usage unless (options.keys - [:project, :configuration]).empty?
        raise Error, usage unless (%w[stages audit].include?(operation) && args.empty?) ||
          (%w[base-image user].include?(operation) && args.length == 2)
        context = resolver.resolve(command, options)
        editor = ProjectEditor.new(context.project)
        if operation == "stages"
          editor.docker_document.stages.each do |stage|
            out.puts JSON.generate(index: stage.index, name: stage.name,
              image: stage.from.image&.source,
              users: stage.users.map { |user| user.identity&.source })
          end
        elsif operation == "audit"
          errors = DockerPolicy.audit(editor.docker_document, language: context.project.language, root: context.project.root)
          errors.each { |error| out.puts error }
          out.puts "Dependency cache ordering: OK" if errors.empty?
          return errors.empty? ? 0 : 1
        else
          GitRepository.new(context.project.root).assert_clean!
          selector = args.first.match?(/\A[0-9]+\z/) ? Integer(args.first, 10) : args.first
          begin
            if operation == "base-image"
              editor.docker_base_image(selector, args.last)
            else
              editor.docker_user(selector, args.last)
            end
          rescue ArgumentError => error
            raise Error, error.message
          end
        end
        return 0
      end
      if GENERATORS.include?(command)
        allowed = [:project, :configuration] + (%w[use codegen assets].include?(command) ? [:target] : [])
        raise Error, "unexpected options" unless (options.keys - allowed).empty?
        context = resolver.resolve(command, options)
        GitRepository.new(context.project.root).assert_clean!
        unless context.project.language == "cpp" || command == "docker" || (command == "use" && args == ["docker"])
          raise Error, "#{command} is currently a C++ project generator"
        end
        editor = ProjectEditor.new(context.project)
        case command
        when "quality"
          raise Error, "usage: quality strict" unless args == ["strict"]
          editor.use("quality")
        when "docker"
          raise Error, "usage: docker" unless args.empty?
          editor.use("docker")
        when "ci"
          raise Error, "usage: ci gitlab" unless args == ["gitlab"]
          editor.use("gitlab")
        when "codegen"
          raise Error, "usage: codegen NAME [--target TARGET]" unless args.length == 1
          editor.codegen(args.first, target: options[:target])
        when "assets"
          raise Error, "usage: assets NAME [--target TARGET]" unless args.length == 1
          editor.assets(args.first, target: options[:target])
        when "use"
          raise Error, "usage: use RECIPE" unless args.length == 1
          editor.use(args.first, target: options[:target])
        when "library"
          raise Error, "usage: library NAME" unless args.length == 1
          editor.library(args.first)
        when "dependency"
          raise Error, "usage: dependency OWNER/REPO@REVISION" unless args.length == 1
          editor.dependency(args.first)
        when "link"
          raise Error, "usage: link TARGET DEPENDENCY" unless args.length == 2
          editor.link(*args)
        when "catch2"
          raise Error, "usage: catch2" unless args.empty?
          editor.use("catch2")
        end
        return 0
      end
      if command == "explain"
        raise Error, "usage: explain COMMAND" unless args.length == 1 && COMMANDS.include?(args.first)
        command = args.shift
        explain = true
      end
      unless COMMANDS.include?(command) && args.empty? && (options.keys - [:project, :configuration, :target]).empty? && (!options[:target] || command == "run")
        raise Error, "usage: new|activate|status|configure|build|test|run|clean|explain"
      end
      context = resolver.resolve(command, options)
      if explain
        out.puts context.bare_argv.shelljoin
      elsif command == "status"
        out.puts "#{context.project.name} #{context.platform}/#{context.configuration}"
      else
        GitRepository.new(context.project.root).assert_clean!
        Languages::Mutations.execute(context, command) do
          Languages.fetch(context.project.language).execute(context, command)
        end
      end
      0
    rescue Error, OptionParser::ParseError, SystemCallError, CMake::AST::EditError, CMake::AST::ParseError, CMake::AST::FileAPI::Error, CMake::AST::Verification::Error => error
      err.puts error.message
      1
    end
  end
end
