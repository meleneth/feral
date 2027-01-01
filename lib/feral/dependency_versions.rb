# frozen_string_literal: true

module Feral
  # One source of truth for native upstream release pins. A system-package
  # compatibility floor may intentionally be lower than the source pin.
  module DependencyVersions
    CMAKE_MINIMUM = "3.31.6"

    Entry = Struct.new(:repo, :tag, :minimum, :previous_tag, :previous_minimum, :hold, :hold_tag, keyword_init: true) do
      def version = tag.delete_prefix("release-").delete_prefix("v")
    end

    CATALOG = {
      "entt" => Entry.new(repo: "skypjack/entt", tag: "v4.0.0", minimum: "4.0.0", previous_tag: "v3.15.0", previous_minimum: "3.15.0"),
      "sml" => Entry.new(repo: "boost-ext/sml", tag: "v1.2.0", minimum: "1.2.0", previous_tag: "v1.1.8", previous_minimum: "1.1.8"),
      "eventpp" => Entry.new(repo: "wqking/eventpp", tag: "v0.1.3", minimum: "0.1.3"),
      "json" => Entry.new(repo: "nlohmann/json", tag: "v3.12.0", minimum: "3.12.0", previous_tag: "v3.11.3", previous_minimum: "3.11.3"),
      "fmt" => Entry.new(repo: "fmtlib/fmt", tag: "12.2.1", minimum: "12.2.1", previous_tag: "12.1.0", previous_minimum: "12.1.0"),
      "sdl3" => Entry.new(repo: "libsdl-org/SDL", tag: "release-3.4.22", minimum: "3.2.6", previous_tag: "release-3.4.0", previous_minimum: "3.2.6"),
      "sdl_ttf" => Entry.new(repo: "libsdl-org/SDL_ttf", tag: "release-3.2.2", minimum: "3.2.2", previous_tag: "release-3.2.2"),
      "catch2" => Entry.new(repo: "catchorg/Catch2", tag: "v3.16.1", minimum: "3.16.1", previous_tag: "v3.5.2"),
      "tracy" => Entry.new(repo: "wolfpld/tracy", tag: "v0.15.1", minimum: "0.15.1", previous_tag: "v0.13.1", previous_minimum: "0.13.1"),
      "ozz" => Entry.new(repo: "guillaumeblanc/ozz-animation", tag: "0.17.0", minimum: "0.17.0", previous_tag: "0.16.0", previous_minimum: "0.16.0"),
      "manyfold" => Entry.new(repo: "meleneth/manyfold", tag: "c1ead808f74c7180ff69e959b85bfe284a98d231", minimum: "0.1.0",
        hold: "Internal commit pin; no stable release is published")
    }.transform_values(&:freeze).freeze

    def self.fetch(name) = CATALOG.fetch(name.to_s)
  end
end
