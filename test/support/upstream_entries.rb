# frozen_string_literal: true

# Entries of runtime/upstreams.yml for the kinds of upstream that the tests of
# the pin watch and the pin move are written for, which the file has no pin
# of the kind for: a GitHub project whose releases stay in a line, one
# whose tags name a dated release, and a page that lists dated files. A test
# that names one of them takes it from here, and gives it the pins and the
# entries of a small checkout of its own.
module UpstreamEntries
  ALL = {
    "libxcrypt" => {
      "pins" => ["libxcrypt"],
      "github" => "besser82/libxcrypt",
      "tag" => '\Av(?<version>\d+\.\d+\.\d+)\z',
      "line" => 1,
      "licenses" => %w[libxcrypt libxcrypt-static libxcrypt-source],
    },
    "openssl" => {
      "pins" => ["musl-ruby.openssl"],
      "github" => "openssl/openssl",
      "tag" => '\Aopenssl-(?<version>\d+\.\d+\.\d+)\z',
      "line" => 2,
      "names" => ["OpenSSL"],
      "licenses" => ["openssl-fledge"],
    },
    "libyaml" => {
      "pins" => ["musl-ruby.libyaml"],
      "github" => "yaml/libyaml",
      "tag" => '\A(?<version>\d+\.\d+\.\d+)\z',
      "licenses" => ["libyaml-fledge"],
    },
    "libffi" => {
      "pins" => ["musl-ruby.libffi"],
      "github" => "libffi/libffi",
      "tag" => '\Av(?<version>\d+\.\d+\.\d+)\z',
      "licenses" => ["libffi-fledge"],
    },
    "ca-certificates" => {
      "pins" => ["musl-ruby.ca-certificates"],
      "current" => '\Acacert-(?<version>\d{4}-\d{2}-\d{2})\z',
      "page" => "https://curl.se/docs/caextract.html",
      "pattern" => 'cacert-(?<version>\d{4}-\d{2}-\d{2})\.pem',
      "names" => ["Mozilla's CA certificates", "cacert", "ca-certificates"],
      "advisories" => { "none" => "A list of certificates, not code, for which OSV has no ecosystem." },
      "checksum" => "beside",
      "licenses" => ["ca-certificates"],
    },
  }.freeze
end
