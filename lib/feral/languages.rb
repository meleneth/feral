require "gast"

module Feral
  module Languages
    module Mutations
      LOCKFILES = {"ruby"=>"Gemfile.lock", "python"=>"uv.lock", "vue"=>"pnpm-lock.yaml"}.freeze

      def self.execute(context, command)
        repository = GitRepository.new(context.project.root)
        language = context.project.language
        if command == "format"
          allowed = -> do
            repository.tracked_files.select do |path|
              case language
              when "cpp" then path.match?(/\A(?:src|include|tests)\/.+\.(?:c|cc|cpp|cxx|h|hh|hpp|hxx)\z/)
              when "ruby" then path.match?(/\A(?:lib|spec)\/.+\.rb\z/) || path == "app.rb" || path == "Gemfile"
              when "python" then path.match?(/\A(?:src|tests)\/.+\.py\z/)
              when "vue" then path.match?(/\A(?:src|tests)\/.+\.(?:ts|js|vue|css|json)\z/)
              end
            end
          end
          repository.tool_transaction("Format #{language} source", allowed: allowed) { yield }
        elsif command == "configure" && LOCKFILES.key?(language)
          repository.tool_transaction("Resolve #{language} dependencies", allowed: -> { [LOCKFILES.fetch(language)] }) { yield }
        else
          yield
        end
      end
    end

    class Adapter
      def initialize(commands, &template)
        @commands, @template = commands.freeze, template
      end

      def scaffold(root, name)
        files = @template.call(name)
        files.each do |relative, content|
          path = File.join(root, relative)
          FileUtils.mkdir_p(File.dirname(path))
          File.binwrite(path, content)
        end
        files.keys
      end

      def execute(context, command, runner: nil)
        runner ||= ->(*args) { system(*args, chdir: context.project.root) }
        steps = @commands.fetch(command) { raise Error, "#{command} unsupported for #{context.project.language}" }
        steps.each do |argv|
          raise Error, "command failed: #{argv.shelljoin}" unless runner.call(*argv)
        end
      end
    end

    class Cpp
      def execute(context, command)
        lifecycle = Lifecycle.new(context)
        raise Error, "#{command} is not installed for C++" unless lifecycle.respond_to?(command.tr("-", "_"))
        lifecycle.public_send(command.tr("-", "_"))
      end
    end

    RUBY = Adapter.new({
      "configure" => [%w[bundle install]],
      "build" => [%w[bundle check]],
      "test" => [%w[bundle exec rspec]],
      "coverage" => [%w[bundle exec rspec]],
      "run" => [%w[bundle exec ruby app.rb]],
      "format" => [%w[bundle exec rubocop -a --only Layout app.rb lib spec Gemfile]],
      "format-check" => [%w[bundle exec rubocop --lint], %w[bundle exec rubocop --only Layout]],
      "lint" => [%w[bundle exec rubocop]],
      "check" => [%w[bundle exec rubocop], %w[bundle exec rspec]]
    }) do |name|
      {
        "Gemfile" => GAST.build {
          source "https://rubygems.org"
          gem "rspec", "~> 3.13"
          gem "simplecov", "~> 0.22"
          gem "rubocop", "~> 1.70"
        }.to_source,
        ".rubocop.yml" => "AllCops:\n  NewCops: enable\n  TargetRubyVersion: 4.0\n  Exclude:\n    - 'coverage/**/*'\n    - 'vendor/**/*'\nStyle/Documentation:\n  Enabled: false\n",
        "lib/application.rb" => "# frozen_string_literal: true\n\nmodule Application\n  def self.message\n    'Hello from #{name}!'\n  end\nend\n",
        "app.rb" => "# frozen_string_literal: true\n\nrequire_relative 'lib/application'\nputs Application.message\n",
        "spec/spec_helper.rb" => "# frozen_string_literal: true\n\nrequire 'simplecov'\nSimpleCov.start do\n  add_filter '/spec/'\n  track_files 'lib/**/*.rb'\n  enable_coverage :branch\nend\nrequire_relative '../lib/application'\n",
        "spec/application_spec.rb" => "# frozen_string_literal: true\n\nrequire_relative 'spec_helper'\n\nRSpec.describe Application do\n  it 'greets' do\n    expect(described_class.message).to eq('Hello from #{name}!')\n  end\nend\n",
        ".gitignore" => "/.feral/\n/coverage/\n/.bundle/\n/vendor/bundle/\n"
      }
    end

    PYTHON = Adapter.new({
      "configure" => [%w[uv sync]],
      "build" => [%w[uv build --no-sources]],
      "test" => [%w[uv run --locked pytest]],
      "coverage" => [%w[uv run --locked pytest --cov=application --cov-report=term-missing --cov-report=html]],
      "run" => [%w[uv run --locked python -m application]],
      "format" => [%w[uv run --locked ruff format src tests]],
      "format-check" => [%w[uv run --locked ruff format --check]],
      "lint" => [%w[uv run --locked ruff check], %w[uv run --locked mypy src]],
      "check" => [%w[uv run --locked ruff format --check], %w[uv run --locked ruff check], %w[uv run --locked mypy src], %w[uv run --locked pytest]]
    }) do |name|
      {
        "pyproject.toml" => <<~TOML,
          [project]
          name = "#{name.downcase.tr('_', '-')}"
          version = "0.1.0"
          requires-python = ">=3.11"
          dependencies = []

          [dependency-groups]
          dev = ["pytest>=8,<10", "pytest-cov>=6,<8", "ruff>=0.9,<1", "mypy>=1.14,<2"]

          [build-system]
          requires = ["hatchling"]
          build-backend = "hatchling.build"

          [tool.hatch.build.targets.wheel]
          packages = ["src/application"]

          [tool.ruff]
          src = ["src", "tests"]

          [tool.mypy]
          strict = true

          [tool.coverage.run]
          branch = true
        TOML
        "src/application/__init__.py" => "def message() -> str:\n    return \"Hello from #{name}!\"\n",
        "src/application/__main__.py" => "from application import message\n\nprint(message())\n",
        "tests/test_application.py" => "from application import message\n\n\ndef test_message() -> None:\n    assert message() == \"Hello from #{name}!\"\n",
        ".gitignore" => "/.feral/\n/.venv/\n/dist/\n/.coverage\n/htmlcov/\n__pycache__/\n.pytest_cache/\n.mypy_cache/\n.ruff_cache/\n"
      }
    end

    VUE = Adapter.new({
      "configure" => [%w[pnpm install]],
      "build" => [%w[pnpm run build]],
      "test" => [%w[pnpm run test]],
      "coverage" => [%w[pnpm run coverage]],
      "run" => [%w[pnpm run dev]],
      "format" => [%w[pnpm run format]],
      "format-check" => [%w[pnpm run format-check]],
      "lint" => [%w[pnpm run lint]],
      "check" => [%w[pnpm run format-check], %w[pnpm run lint], %w[pnpm run test], %w[pnpm run build]]
    }) do |name|
      package = {
        "name"=>name.downcase.tr("_","-"), "version"=>"0.1.0", "private"=>true, "type"=>"module",
        "scripts"=>{"dev"=>"vite", "build"=>"vue-tsc --noEmit && vite build", "test"=>"vitest run",
          "coverage"=>"vitest run --coverage", "format"=>"prettier --write src tests",
          "format-check"=>"prettier --check src tests", "lint"=>"eslint src tests --max-warnings 0"},
        "dependencies"=>{"vue"=>"^3.5.0"},
        "devDependencies"=>{"vite"=>"^6.0.0", "@vitejs/plugin-vue"=>"^5.2.0", "typescript"=>"~5.7.0",
          "vue-tsc"=>"^2.2.0", "vitest"=>"^3.0.0", "@vitest/coverage-v8"=>"^3.0.0",
          "eslint"=>"^9.0.0", "@eslint/js"=>"^9.0.0", "eslint-plugin-vue"=>"^9.32.0",
          "typescript-eslint"=>"^8.0.0", "prettier"=>"^3.4.0"}
      }
      {
        "package.json"=>JSON.pretty_generate(package)+"\n",
        "index.html"=>"<!doctype html><html lang=\"en\"><head><meta charset=\"UTF-8\"><title>#{name}</title></head><body><div id=\"app\"></div><script type=\"module\" src=\"/src/main.ts\"></script></body></html>\n",
        "vite.config.ts"=>"import { defineConfig } from 'vite';\nimport vue from '@vitejs/plugin-vue';\nexport default defineConfig({ plugins: [vue()], server: { port: 12333, strictPort: true } });\n",
        "tsconfig.json"=>JSON.pretty_generate({"compilerOptions"=>{"target"=>"ES2022","module"=>"ESNext","moduleResolution"=>"Bundler","strict"=>true,"skipLibCheck"=>true,"noEmit"=>true},"include"=>["src/**/*.ts","src/**/*.vue","tests/**/*.ts"]})+"\n",
        "src/main.ts"=>"import { createApp } from 'vue';\nimport App from './App.vue';\n\ncreateApp(App).mount('#app');\n",
        "src/App.vue"=>"<script setup lang=\"ts\">\nimport { message } from './message';\n</script>\n\n<template>\n  <h1>{{ message() }}</h1>\n</template>\n",
        "src/message.ts"=>"export function message(): string {\n  return 'Hello from #{name}!';\n}\n",
        "tests/message.test.ts"=>"import { expect, test } from 'vitest';\nimport { message } from '../src/message';\n\ntest('greets', () => {\n  expect(message()).toBe('Hello from #{name}!');\n});\n",
        "eslint.config.js"=>"import js from '@eslint/js';\nimport vue from 'eslint-plugin-vue';\nimport ts from 'typescript-eslint';\nexport default [js.configs.recommended, ...ts.configs.recommended, ...vue.configs['flat/recommended'], { files: ['**/*.vue'], languageOptions: { parserOptions: { parser: ts.parser } } }];\n",
        ".prettierrc.json"=>"{\"singleQuote\":true,\"semi\":true}\n",
        ".gitignore"=>"/.feral/\n/node_modules/\n/dist/\n/coverage/\n"
      }
    end

    ADAPTERS = {"cpp"=>Cpp.new, "ruby"=>RUBY, "python"=>PYTHON, "vue"=>VUE}.freeze
    def self.fetch(language) = ADAPTERS.fetch(language)
  end
end
