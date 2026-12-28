# Preparing a MacBridge release

## Protect the existing identity once

Keep a verified, encrypted offline backup of the **whole signing folder**, including the old password file. Recovery on another Mac requires this backup. Never paste the password into a command, log or chat. Keep the existing signing folder at its original location.

1. Migration expects the original 48-byte password file. If it differs, stop and preserve it. With the original signing folder configured, run `scripts/signing.sh migrate` on the owner's Mac. Approve the request. This checks the old password, stores an encrypted copy in Keychain and uses the Secure Enclave to recover it and unlock the same file keychain. It leaves the old file in place.
2. After confirming the backup, run `scripts/signing.sh finish-migration`. Approve again. Only a matching password and a successful second unlock allow removal of the old file. Builds refuse to sign while it remains.
3. If either step fails, stop and keep the original folder and backup intact. Retry an interrupted migration with the same folder. Never create a replacement release identity. The no-argument setup is for new local builds only.

## Prepare, then review

1. Once the approved commit is on main, choose **Actions → Tests → Run workflow** on main. This skips the Swift caches. Wait for success and copy the numeric run ID from its URL.
2. Get the lowercase SHA-256 fingerprint of the signing certificate from a trusted previous release. In an empty working folder, run `codesign --verify --strict MacBridge.app`, then `codesign -d --extract-certificates=previous MacBridge.app` and `shasum -a 256 previous0`.
3. Check out that exact commit. Staged and unstaged changes to tracked files block preparation. Untracked files can stay in place because only the committed source from `git archive` enters the build. With `MACBRIDGE_BUILD` and `MACBRIDGE_SIGNING` configured, run `scripts/release.sh RUN_ID CERTIFICATE_SHA256`. Approve signing on the Mac. The script checks GitHub's public run record and verifies the signature and certificate before and after ZIP extraction. Only a verified ZIP and checksum reach the `ready` folder.
4. Review the app, compare every page with 1.1.0 and test the update on the owner's Mac. Check `shasum -a 256 -c MacBridge.zip.sha256` in the reported directory. Keep the checksum for separate publication with the ZIP after owner approval. The script never installs, pushes or publishes.
