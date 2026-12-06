FROM ruby:4.0.10-trixie
RUN apt-get update && apt-get install -y --no-install-recommends cmake g++ git && rm -rf /var/lib/apt/lists/*
WORKDIR /workspace
COPY . .
RUN bundle install
CMD ["bundle", "exec", "rake"]
