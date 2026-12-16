require "spec_helper"

RSpec.describe Feral::DockerPolicy do
  it "constructs a manifest-only dependency stage for each managed language" do
    Dir.mktmpdir do |root|
      %w[ruby python vue].each do |language|
        policy=described_class::POLICIES.fetch(language)
        policy.fetch(:manifests).each { |name| File.write(File.join(root,name),"") }
        project=Struct.new(:root,:language).new(root,language)
        document=described_class.generate(project)
        deps=document.stage("dependencies")
        test=document.stage("test")
        expect(deps.instructions_of(DAST::Copy).length).to eq(1)
        expect(deps.instructions_of(DAST::Copy).first.simple_tokens.map(&:source)).to eq(policy.fetch(:manifests)+["./"])
        expect(deps.instructions_of(DAST::Run).last.to_source).to include(policy.fetch(:install))
        expect(test.from.image.source).to eq("dependencies")
        expect(test.instructions_of(DAST::Copy).first.simple_tokens.map(&:source)).to eq([".","."])
        expect(described_class.audit(document,language: language,root: root)).to be_empty
      end
    end
  end

  it "requires dependency resolution before generation" do
    Dir.mktmpdir do |root|
      File.write(File.join(root,"Gemfile"),"")
      project=Struct.new(:root,:language).new(root,"ruby")
      expect { described_class.generate(project) }.to raise_error(Feral::Error,/Gemfile.lock/)
    end
  end

  it "detects the Siren regression" do
    doc=DAST.parse("FROM ruby:4.0.10-trixie\nCOPY . .\nRUN bundle install\n")
    expect(described_class.audit(doc,language: "ruby").join).to include("follows application source")
  end

  it "tracks inherited source taint and independent stages" do
    doc=DAST.parse(<<~DOCKER)
      FROM ruby:4.0.10-trixie AS source
      COPY . .
      FROM source AS bad
      RUN bundle install
      FROM ruby:4.0.10-trixie AS good
      COPY Gemfile Gemfile.lock ./
      RUN bundle install
      FROM good AS test
      COPY . .
      CMD ["bundle","exec","rspec"]
    DOCKER
    errors=described_class.audit(doc,language: "ruby")
    expect(errors.join).to include("stage bad:")
    expect(errors.join).not_to include("stage good:","stage test:")
  end

  it "rejects non-manifest source copies before dependency installation" do
    doc=DAST.parse("FROM node:26.14.0-trixie\nCOPY package.json package-lock.json ./\nCOPY src ./src\nRUN npm ci\n")
    expect(described_class.audit(doc,language: "vue").join).to include("follows application source")
  end

  it "detects missing lockfiles for frozen installs" do
    doc=DAST.parse("FROM node:26.14.0-trixie\nCOPY package.json ./\nRUN npm ci\n")
    expect(described_class.audit(doc,language: "vue").join).to include("package-lock.json")
  end

  it "accepts the fixed Siren Ruby layer ordering" do
    doc=DAST.parse(<<~DOCKER)
      FROM ruby:4.0.10-trixie AS dependencies
      COPY Gemfile* siren.gemspec ./
      RUN bundle install
      FROM dependencies AS source
      COPY . .
    DOCKER
    expect(described_class.audit(doc,language: "ruby")).to be_empty
  end
end
