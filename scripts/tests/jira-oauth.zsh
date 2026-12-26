#!/bin/zsh
# Exercise only the loopback test broker and the in-memory Atlassian substitute.
set -eu
cd "${0:A:h:h:h}"
python3 scripts/package-jira-service.py --check
python3 scripts/check-remote-parity.py
node --test services/jira-oauth/server.test.mjs
