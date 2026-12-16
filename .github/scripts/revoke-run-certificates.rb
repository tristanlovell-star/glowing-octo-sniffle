#!/usr/bin/env ruby
# Revokes the signing certificates that Xcode created during this CI run.
#
# Every TestFlight run happens on a brand-new machine, so automatic signing
# asks Apple for a new certificate each time. The private key only ever lives
# on that machine and is thrown away with it, which leaves a useless
# certificate on the developer account. Enough of those and Apple refuses to
# make any more ("maximum number of certificates").
#
# This only touches certificates whose private key is in this machine's
# keychain, so certificates made anywhere else (your Mac, Xcode Cloud,
# Apple's cloud-managed ones) are never revoked.
#
# With --stale (run before signing) it instead clears out development
# certificates left behind by earlier CI runs: ones Apple lists as
# "Created via API", which is how it names certificates made with an App Store
# Connect API key rather than by a person in Xcode. A leftover one for a runner
# with the same machine name makes Xcode refuse to sign ("already has an Apple
# Development signing certificate for this machine").
#
# Needs ASC_KEY_ID, ASC_ISSUER_ID and KEY_PATH (path to the .p8 file).
# Uses only the Ruby standard library. Never fails the build.

require "base64"
require "json"
require "net/http"
require "openssl"
require "uri"

API = "https://api.appstoreconnect.apple.com"

def b64(data)
  Base64.urlsafe_encode64(data).delete("=")
end

# App Store Connect wants an ES256 JWT. OpenSSL returns the signature as DER,
# JWT wants the two 32-byte numbers back to back.
def token(key_id, issuer_id, key_pem)
  now = Time.now.to_i
  header = { alg: "ES256", kid: key_id, typ: "JWT" }
  claims = { iss: issuer_id, iat: now, exp: now + 600, aud: "appstoreconnect-v1" }
  input = "#{b64(header.to_json)}.#{b64(claims.to_json)}"
  der = OpenSSL::PKey.read(key_pem).sign(OpenSSL::Digest.new("SHA256"), input)
  raw = OpenSSL::ASN1.decode(der).value.map { |n| n.value.to_s(2).rjust(32, "\x00".b) }.join
  "#{input}.#{b64(raw)}"
end

def normalise(serial)
  serial.to_s.upcase.sub(/\A0+/, "")
end

# Serial numbers of the Apple signing identities (certificate + private key)
# in this machine's keychains.
def local_serials
  hashes = `security find-identity -v -p codesigning 2>/dev/null`
           .scan(/^\s*\d+\)\s+([0-9A-F]{40})\s+"(?:Apple|iPhone|Mac) /).flatten.uniq
  return [] if hashes.empty?

  pems = `security find-certificate -a -p 2>/dev/null`
         .scan(/-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----/m)
  pems.filter_map do |pem|
    cert = OpenSSL::X509::Certificate.new(pem)
    sha1 = OpenSSL::Digest::SHA1.hexdigest(cert.to_der).upcase
    normalise(cert.serial.to_s(16)) if hashes.include?(sha1)
  rescue OpenSSL::X509::CertificateError
    nil
  end.uniq
end

def request(klass, url, jwt)
  uri = URI(url)
  req = klass.new(uri)
  req["Authorization"] = "Bearer #{jwt}"
  Net::HTTP.start(uri.host, uri.port, use_ssl: true, read_timeout: 30) { |http| http.request(req) }
end

def main
  key_id, issuer_id, key_path = ENV.values_at("ASC_KEY_ID", "ASC_ISSUER_ID", "KEY_PATH")
  if [key_id, issuer_id, key_path].any? { |v| v.to_s.empty? } || !File.exist?(key_path)
    puts "No App Store Connect key available; nothing to tidy up."
    return
  end

  stale = ARGV.include?("--stale")
  serials = stale ? [] : local_serials
  if !stale && serials.empty?
    puts "This run created no signing certificates; nothing to revoke."
    return
  end

  jwt = token(key_id, issuer_id, File.read(key_path))
  url = "#{API}/v1/certificates?limit=200&fields%5Bcertificates%5D=serialNumber,name,displayName,certificateType"
  revoked = 0
  while url
    res = request(Net::HTTP::Get, url, jwt)
    unless res.is_a?(Net::HTTPSuccess)
      puts "::warning::Could not list certificates (HTTP #{res.code}); none were revoked."
      return
    end
    body = JSON.parse(res.body)
    body.fetch("data", []).each do |cert|
      attrs = cert["attributes"] || {}
      if stale
        development = attrs["certificateType"].to_s.include?("DEVELOPMENT")
        from_ci = "#{attrs['name']} #{attrs['displayName']}".downcase.include?("created via api")
        puts "Found #{attrs['certificateType']} certificate \"#{attrs['displayName']}\"#{' (left by CI)' if development && from_ci}."
        next unless development && from_ci
      else
        next unless serials.include?(normalise(attrs["serialNumber"]))
      end

      del = request(Net::HTTP::Delete, "#{API}/v1/certificates/#{cert['id']}", jwt)
      if del.is_a?(Net::HTTPSuccess)
        revoked += 1
        puts "Revoked #{attrs['certificateType']} certificate #{stale ? 'left by an earlier run' : 'made by this run'}."
      else
        puts "::warning::Could not revoke a #{attrs['certificateType']} certificate (HTTP #{del.code}). " \
             "The API key may not be allowed to revoke certificates."
      end
    end
    url = body.dig("links", "next")
  end
  puts stale ? "Revoked #{revoked} leftover CI certificate(s)." : "Revoked #{revoked} of #{serials.size} certificate(s) created on this machine."
end

begin
  main
rescue StandardError => e
  puts "::warning::Certificate tidy-up skipped: #{e.class}: #{e.message}"
end
