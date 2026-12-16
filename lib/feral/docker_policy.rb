# frozen_string_literal: true
module Feral
  # Native package managers own dependency resolution. Docker generation owns
  # the cache boundary; never copy application files into an installation layer.
  # This policy is intentionally limited to the standalone adapter layouts.
  module DockerPolicy
    POLICIES = {
      "ruby" => {image: "ruby:4.0.10-trixie", manifests: %w[Gemfile Gemfile.lock],
                 install: "BUNDLE_FROZEN=true bundle install", test: %w[bundle exec rspec],
                 ignore: %w[.bundle vendor/bundle coverage pkg *.gem]},
      "python" => {image: "python:3.13-trixie", manifests: %w[pyproject.toml uv.lock],
                   bootstrap: "pip install --no-cache-dir uv==0.9.18",
                   install: "uv sync --locked --no-install-project",
                   test: ["sh","-c","PYTHONPATH=src uv run --no-sync pytest"],
                   ignore: %w[.venv __pycache__ .pytest_cache .ruff_cache .mypy_cache dist htmlcov]},
      "vue" => {image: "node:26.14.0-trixie", manifests: %w[package.json pnpm-lock.yaml],
                bootstrap: "npm install --global pnpm@10.11.0",
                install: "pnpm install --frozen-lockfile",
                test: %w[pnpm run test], ignore: %w[node_modules dist coverage]}
    }.freeze
    BASE_IGNORE=%w[.git build .feral].freeze
    # Recognize literal package install commands, not arbitrary shell programs.
    INSTALL=/\b(?:bundle\s+install|uv\s+sync|(?:npm|pnpm|yarn)\s+(?:ci|install)|pip(?:3)?\s+install|apt-get\s+install)\b/
    module_function

    def generate(project)
      policy=POLICIES.fetch(project.language)
      manifests=policy.fetch(:manifests).dup
      if project.language=="ruby"
        manifests.concat(Dir.glob("*.gemspec",base: project.root).sort)
      end
      manifests.each do |name|
        path=File.join(project.root,name)
        raise Error,"missing dependency manifest #{name}; run feral configure and commit first" unless File.file?(path) && !File.symlink?(path)
      end
      document=DAST.build do
        from(policy.fetch(:image),as: "dependencies") do
          workdir "/workspace"
          append_run policy[:bootstrap] if policy[:bootstrap]
          append_copy(*manifests,"./")
          append_run policy.fetch(:install)
        end
        from("dependencies",as: "test") do
          append_copy ".","."
          cmd policy.fetch(:test)
        end
      end
      errors=audit(document,language: project.language,root: project.root)
      raise Error,errors.join("; ") unless errors.empty?
      document
    end

    def ignore(language)
      (BASE_IGNORE+POLICIES.fetch(language).fetch(:ignore)).uniq.join("\n")+"\n"
    end

    # Conservative structural check. A context copy other than a known
    # dependency declaration taints the layer and all descendant stages.
    # COPY --from is considered tainted, unless its source stage is known
    # and has not consumed application source. Unknown syntax is reported
    # rather than silently accepted as a manifest copy.
    def audit(document,language:,root: nil)
      errors=[]
      states={}
      document.stages.each do |stage|
        label=stage.name || stage.index.to_s
        image=stage.from.image&.source
        inherited=states[image&.downcase]
        tainted=inherited ? inherited.fetch(:tainted) : false
        manifests=inherited ? inherited.fetch(:manifests).dup : []
        stage.instructions.each do |node|
          case node.keyword
          when "COPY","ADD"
            args=copy_arguments(node)
            if args.nil?
              tainted=true
              next
            end
            source_stage,sources=args
            if source_stage
              source=states[source_stage.downcase]
              tainted ||= !source || source.fetch(:tainted)
            elsif node.keyword=="COPY" && sources.all? { |name| manifest?(name,root: root) }
              manifests.concat(sources)
            else
              tainted=true
            end
          when "RUN"
            source=node.to_source
            tainted=true if source.match?(/--mount=[^\n]*type=bind/) || source.match?(/--mount=type=bind/)
            next unless source.match?(INSTALL)
            if tainted
              errors << "stage #{label}: dependency installation follows application source (#{source.strip})"
            end
            required=required_manifests(source)
            required.each do |manifest|
              unless manifests.any? { |name| File.fnmatch?(name,manifest) }
                errors << "stage #{label}: #{manifest} must precede dependency installation"
              end
            end
          end
        end
        state={tainted: tainted,manifests: manifests}
        states[stage.index.to_s]=state
        states[stage.name.downcase]=state if stage.name
      end
      errors.uniq
    end

    def copy_arguments(node)
      tokens=node.simple_tokens&.map(&:source)
      return nil unless tokens
      from=nil
      if tokens.first&.start_with?("--from=")
        from=tokens.shift.delete_prefix("--from=")
      end
      return nil if tokens.size<2 || tokens.any? { |t| t.start_with?("--") }
      [from,tokens[0...-1].map { |t| t.delete_prefix("./") }]
    end

    def manifest?(name,root:)
      return true if %w[Gemfile Gemfile.lock Gemfile* pyproject.toml uv.lock package.json package-lock.json package*.json pnpm-lock.yaml yarn.lock].include?(name)
      return false unless name.match?(/\A[a-zA-Z0-9_.-]+\.gemspec\z/)
      !root || File.file?(File.join(root,name))
    end

    def required_manifests(command)
      case command
      when /\bbundle\s+install\b/ then %w[Gemfile]
      when /\buv\s+sync\b/ then %w[pyproject.toml uv.lock]
      when /\bpnpm\s+install\b/ then %w[package.json pnpm-lock.yaml]
      when /\bnpm\s+ci\b/ then %w[package.json package-lock.json]
      when /\bnpm\s+install\b/
        command.match?(/(?:--global|-g)(?:\s|$)/) ? [] : %w[package.json]
      when /\byarn\s+install\b/ then %w[package.json yarn.lock]
      else []
      end
    end
  end
end
