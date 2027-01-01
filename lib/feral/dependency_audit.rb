require "json"
require "net/http"
require "uri"
require_relative "dependency_versions"

module Feral
  # Explicit maintainer check; never runs during deterministic project generation.
  class DependencyAudit
    class AuditError < StandardError; end
    Result = Struct.new(:name, :pin, :latest, :state, :detail, keyword_init: true)

    def initialize(fetch: method(:latest_release))
      @fetch = fetch
    end

    def run
      DependencyVersions::CATALOG.map do |name, version|
        if version.tag.match?(/\A[0-9a-f]{40}\z/)
          next Result.new(name: name, pin: version.tag, state: "commit-pin", detail: version.hold)
        end
        begin
          latest = @fetch.call(version.repo)
          unless latest.is_a?(Hash) && latest["tag_name"].is_a?(String) &&
                 !latest["draft"] && !latest["prerelease"]
            raise AuditError, "upstream did not return a stable release"
          end
          tag = latest.fetch("tag_name")
          state = tag == version.tag ? "current" : version.hold_tag == tag ? "held" : "outdated"
          Result.new(name: name, pin: version.tag, latest: tag, state: state, detail: version.hold)
        rescue StandardError => error
          Result.new(name: name, pin: version.tag, state: "error", detail: "#{version.repo}: #{error.message}")
        end
      end
    end

    def self.failed?(results) = results.any? { |result| %w[outdated error].include?(result.state) }

    private

    def latest_release(repo)
      uri = URI("https://api.github.com/repos/#{repo}/releases/latest")
      request = Net::HTTP::Get.new(uri)
      request["Accept"] = "application/vnd.github+json"
      request["User-Agent"] = "Feral-dependency-audit"
      token = ENV["GITHUB_TOKEN"]
      request["Authorization"] = "Bearer #{token}" if token && !token.empty?
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) do |http|
        http.request(request)
      end
      raise AuditError, "GitHub release API returned HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)
      JSON.parse(response.body)
    end
  end
end
