#!/bin/zsh
# Exercise only the loopback test broker and the in-memory Atlassian substitute.
set -eu
cd "${0:A:h:h:h}"
node --test services/jira-oauth/server.test.mjs
