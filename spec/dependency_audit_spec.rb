require "spec_helper"
require_relative "../lib/feral/dependency_audit"

RSpec.describe Feral::DependencyAudit do
  def releases(overrides = {})
    lambda do |repo|
      entry = Feral::DependencyVersions::CATALOG.values.find { |item| item.repo == repo }
      {"tag_name" => overrides.fetch(repo, entry.tag), "draft" => false, "prerelease" => false}
    end
  end

  it "reports outdated pins and internal commit pins" do
    results = described_class.new(fetch: releases("fmtlib/fmt" => "12.2.2")).run
    by_name = results.to_h { |result| [result.name, result] }
    expect(by_name.fetch("fmt")).to have_attributes(pin: "12.2.1", latest: "12.2.2", state: "outdated")
    expect(by_name.fetch("ozz")).to have_attributes(state: "current", latest: "0.17.0")
    expect(by_name.fetch("manyfold").state).to eq("commit-pin")
    expect(described_class.failed?(results)).to be true
  end

  it "flags future Ozz releases instead of leaving an indefinite compatibility hold" do
    results = described_class.new(fetch: releases("guillaumeblanc/ozz-animation" => "0.18.0")).run
    expect(results.find { |result| result.name == "ozz" }.state).to eq("outdated")
  end

  it "passes when all upstream releases are current" do
    results = described_class.new(fetch: releases).run
    expect(described_class.failed?(results)).to be false
    expect(Feral::Android::SDL).to eq(Feral::Recipes.fetch("sdl3").revision)
    expect(Feral::Android::CMAKE).to eq(Feral::DependencyVersions::CMAKE_MINIMUM)
    expect(Feral::Recipes.fetch("ozz").revision).to eq("0.17.0")
  end

  it "reports the failed upstream lookup instead of guessing a release" do
    results = described_class.new(fetch: ->(repo) { raise "HTTP 403 for #{repo}" }).run
    expect(results.find { |result| result.name == "entt" }).to have_attributes(state: "error", detail: /skypjack\/entt.*403/)
    expect(described_class.failed?(results)).to be true
  end
end
