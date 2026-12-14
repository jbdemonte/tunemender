# 099 — Managed certificates for the local web remote

**Internal proposal, awaiting review and approval.** Ship 098 unchanged. V1
has no managed option, service address, enrollment request, DNS publication,
certificate provisioning or announcement. Keep this proposal out of the app,
help, release notes and README. No domain has been selected here.
`remote.example.com` is illustrative.

## Goal

After opt-in, a phone scans a QR code and connects directly to the Mac over
browser-trusted HTTPS on the home network. No certificate installation on the
phone, Internet-facing listener, port forwarding or playback relay. The
operator provides naming and certificate management only. This follows the
user experience of [Plex secure connections](https://support.plex.tv/articles/206225077-how-to-use-secure-server-connections/).
TuneMender would operate its own infrastructure.

## Deployment prerequisites

- Get separate approval for the domain, operator, DNS provider, operating
  costs, privacy policy and rollout. Use a dedicated registered domain isolated
  from websites, cookies and login services. Protect registration, renewals,
  DNS and CA accounts. Document emergency revocation and service shutdown.
- Public names and addresses are a privacy trade-off. The operator sees the
  source IP, a random installation identifier, the selected private IPv4 and
  public keys. The A record is publicly queryable while active. Issued names
  can remain visible in [certificate transparency logs](https://letsencrypt.org/docs/ct-logs/).
  Explain this and the Internet dependency before enrollment. Never include a
  user name, device name, IP, library name or pairing secret in a hostname.
- Define abuse controls and a pilot size within the issuer's [rate limits](https://letsencrypt.org/docs/rate-limits/).
  Budget new orders across all installations sharing the registered domain.
  Use a test CA for development and obtain capacity before wider deployment.

## Enrollment and renewal

1. On explicit opt-in, generate separate installation and TLS signing keys in
   the macOS Keychain. Keep private keys non-exportable and local. The Mac
   proves possession of the installation key over HTTPS to the enrollment
   service. The service assigns a unique random label with at least 128 bits
   of entropy under the dedicated zone. Never recycle names.
2. Bind enrollment to that installation public key. Authenticate every
   subsequent request with a signed, short-lived, single-use server challenge
   covering the operation, installation and payload. Apply per-installation,
   source and global quotas. Make retries idempotent. Allow only the assigned
   name and a single canonical private IPv4 from the selected local interface.
3. The Mac signs a certificate signing request for that exact DNS name. Verify
   the signature and name on the service. Refuse wildcard or additional names.
   Use [ACME DNS-01](https://letsencrypt.org/docs/challenge-types/#dns-01-challenge)
   for issuance. Restrict DNS permissions to the required records, remove
   challenge TXT records after validation and keep all issuer and DNS credentials
   on the service. Return the public chain to the Mac. Never ship a shared key.
4. Check the chain, validity interval, host, server usage and key match locally
   before activating the identity. Follow issuer renewal guidance with jitter,
   bounded retries and backoff. Swap validated identities atomically. Keep a
   currently valid identity if renewal fails. Stop serving at expiry or revocation.
5. Publish the selected private A record under a short renewable lease only
   while the remote is enabled. Remove it on stop or lease expiry. On address
   change, stop the listener and clear all sessions before republishing. A
   stable name allows address changes without new certificates. On disconnect
   from the service, allow already established local sessions only while both
   the lease and certificate are valid. On unenrollment, request revocation,
   remove the record and local keys and expire the registration. Provide a
   recovery procedure for lost keys. Minimize logs and define retention before
   starting the pilot.

## Mac and browser

- Extend `RemoteEndpoint` to distinguish the advertised DNS authority from
  the private socket address. Bind `RemoteListener` to the selected interface
  only. Configure Network.framework with the validated identity and full chain,
  TLS 1.2 or newer and HTTP/1.1. Accept only private peers with the expected
  server name, exact Host and matching HTTPS Origin for API requests.
- Advertise `https://<label>.remote.example.com:<port>/` only after a successful
  local resolution and TLS check. Keep the 098 invitation in the fragment,
  manual entry, matching numbers, Mac approval, per-tab sessions and revocation.
  Keep all page assets, commands, searches, cover art and audio local. Never
  post pairing data to the enrollment service.
- Keep typing and keyboard dictation. Show the microphone only for confirmed
  on-device speech recognition in a secure context. No cloud fallback.
- DNS filters can block private answers for public names. Report the failure
  and allow retry. Never bypass certificate warnings, change router settings,
  silently downgrade, redirect or transfer sessions between modes. Starting
  local HTTP requires a separate explicit choice and a fresh invitation.

## Acceptance before exposure

1. With the feature unavailable or off, verify zero provisioning traffic and
   no visible controls. Repeat 098 in a disconnected home network.
2. In isolated fixtures, test enrollment, quotas, duplicate requests, key
   separation, renewal, expiry, lost keys, lease cleanup after a crash, DNS
   delays, blocked private answers, network changes and service outages.
   Check logs and bundle contents for private data and service credentials.
3. With an approved pilot domain, check browser trust on physical iOS Safari
   and Android Chrome. Pair two phones, search, operate the queue, revoke one,
   switch networks and stop. Confirm that local commands never traverse the
   service and no HTTP listener runs alongside HTTPS.
4. Repeat the Swift, WebKit, localization and packaging checks in 098. Require
   operational and privacy review before enabling or documenting the feature.
