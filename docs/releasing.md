# Preparing a MacBridge release

## Protect the existing identity once

Keep a verified, encrypted offline backup of the **whole signing folder**, including the old password file. Recovery on another Mac requires this backup. Never paste the password into a command, log or chat. Keep the existing signing folder at its original location, outside disposable build folders. Use its real path, with no symbolic links. Only the owner should have access (mode 700, no extra access list).

1. Migration expects the original 48-byte password file. If it differs, stop and preserve it. With the original signing folder configured, run `scripts/signing.sh migrate` on the owner's Mac. Press the moon on the MacBridge card and use Touch ID. The card checks the original password against the file keychain before storing an encrypted copy in the login keychain. It uses the Secure Enclave to recover the password and unlock the same file keychain again. It leaves the old file in place.
2. With the original backup verified, run `scripts/signing.sh finish-migration`. Approve again. Only a matching password and another successful unlock allow removal of the old file. Builds refuse to sign while it remains.
3. If either step fails, stop and keep the original folder and backup intact. Retry an interrupted migration with the same folder. Never create a replacement release identity. The no-argument setup is for new local builds only.

## Keep the original signing card

The first migration or local setup builds a private `.signing-card/MacBridge.app` and saves its executable checksum in `.signing-card.sha256` inside the signing folder. Keychain access can depend on this exact build. Every checkout and release archive uses that same card. Its own version stays fixed. The signing request shows the version of the app being signed. The card stays out of the download.

Keep the original offline backup. Include the hidden card folder and checksum in future encrypted backups. If verification fails, stop and preserve the folder. Restore the matching card and checksum from a backup on the same Mac if available. Never rebuild, re-sign or replace the checksum to get past a failed check. The checksum can detect accidental replacement, but someone able to rewrite both files could replace it too. Protect the entire folder. The Secure Enclave key belongs to this Mac.

For an offline packaging check, set `MACBRIDGE_BUILD` to a disposable build folder and run `scripts/signer.sh check`. It creates its own temporary signing folder, checks the app and simulated approvals, and removes the fixture on exit. It ignores local signing settings and never starts the signing app. This does not test real Touch ID or Keychain access.

## Prepare, then review

1. Once the approved commit is on main, choose **Actions → Tests → Run workflow** on main. This skips the Swift caches. Wait for success and copy the numeric run ID from its URL.
2. Get the lowercase SHA-256 fingerprint of the signing certificate from a trusted previous release. In an empty working folder, run `codesign --verify --strict MacBridge.app`, then `codesign -d --extract-certificates=previous MacBridge.app` and `shasum -a 256 previous0`.
3. Check out that exact commit. Staged and unstaged changes to tracked files block preparation. Untracked files can stay in place because only the committed source from `git archive` enters the build. With `MACBRIDGE_BUILD` and `MACBRIDGE_SIGNING` configured, run `scripts/release.sh RUN_ID CERTIFICATE_SHA256`. Approve signing on the Mac. The script checks GitHub's public run record and verifies the signature and certificate before and after ZIP extraction. Only a verified ZIP and checksum reach the `ready` folder.
4. Review the app, compare every page with 1.1.0 and test the update on the owner's Mac. Check `shasum -a 256 -c MacBridge.zip.sha256` in the reported directory. Keep the checksum for separate publication with the ZIP after owner approval. The script never installs, pushes or publishes.
