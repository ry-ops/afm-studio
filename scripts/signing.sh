# Sourced by build-app.sh and install.sh. Sets SIGN to the local identity when it exists, else "-" (ad hoc),
# and SIGN_FLAGS to extra codesign options.
SIGN_NAME="${AFM_SIGN_IDENTITY:-AFM Studio Local Signing}"
SIGN_FLAGS=""
if security find-identity -v -p codesigning 2>/dev/null | grep -qF "\"$SIGN_NAME\""; then
  SIGN="$SIGN_NAME"
  SIGN_NOTE="with \"$SIGN_NAME\""
  # Apple notarizes only apps signed with the hardened runtime and a secure timestamp.
  case "$SIGN_NAME" in "Developer ID Application:"*) SIGN_FLAGS="--options runtime --timestamp" ;; esac
else
  SIGN="-"
  SIGN_NOTE="ad hoc (run scripts/make-signing-identity.sh so the Keychain remembers your approvals across rebuilds)"
fi
