# frozen_string_literal: true

require "spec_helper"
require "feral/sml"

RSpec.describe Feral::SML do
  it "generates typed events, injected action parameters and explicit transitions" do
    source = described_class.machine("Client") do
      state :idle, initial: true
      state :connected
      event :login, fields: {id: "int"}
      action :accept, parameters: "const event_login& event, int& player_id", body: <<~CPP
        player_id = event.id;
      CPP
      transition :idle, :login, to: :connected, action: :accept
    end
    expect(source).to include("struct event_login {", "int id;", "player_id = event.id;")
    expect(source).to include("*state<state_idle> + event<event_login> / action_accept{} = state<state_connected>")
  end

  it "rejects duplicate declarations" do
    expect do
      described_class.machine("Client") do
        state :idle, initial: true
        state :idle
      end
    end.to raise_error(ArgumentError, /duplicate/)
  end

  it "rejects ambiguous transitions" do
    expect do
      described_class.machine("Client") do
        state :idle, initial: true
        state :connected
        event :login
        transition :idle, :login, to: :connected
        transition :idle, :login, to: :idle
      end
    end.to raise_error(ArgumentError, /ambiguous/)
  end

  it "rejects undeclared destinations" do
    expect do
      described_class.machine("Client") do
        state :idle, initial: true
        event :login
        transition :idle, :login, to: :missing
      end
    end.to raise_error(ArgumentError, /unknown state/)
  end
end
