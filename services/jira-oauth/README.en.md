# Jira Cloud sign-in for Tagwerk

## On your iPhone

Go to **Settings → Remote · Jira**. If the service is already configured, tap **Sign in with Jira**. Otherwise choose **Set up Jira sign-in**, enter the HTTPS address supplied by your operator and check the service. Review the hostname and permissions. A successful check confirms the protocol only. Use a provider you trust, as the service handles authorization codes and session renewal. Sign in with your own Atlassian account in the system browser and select your Jira site.

The session and service address stay in the device keychain. Unlock the device once after restarting. The app renews the session automatically while the grant is valid. You may need to sign in again after sign-out, revocation or expiry. For private services, connect to the appropriate network for sign-in and renewal. To change the service, sign out first. Revoke a grant at [Connected apps](https://id.atlassian.com/manage-profile/apps).

## For the operator

Use one [Atlassian OAuth 2.0 integration](https://developer.atlassian.com/cloud/jira/platform/oauth-2-3lo-apps/) per deployment. For other users, an authorized operator must enable sharing under **Distribution** and comply with the organization’s access controls. Private integrations are limited to their owner. Follow [Atlassian's policy](https://developer.atlassian.com/cloud/jira/platform/basic-auth-for-rest-apis/) and never require individual end users to register an app or provide API tokens.

1. Reserve a dedicated HTTPS hostname on port 443. Replace `login.example.org` in all examples. The exact callback URL is `https://login.example.org/callback`. The app return URL is `tagwerk://jira/callback`. Only the HTTPS URL belongs in the Atlassian registration.
2. Select the least privileged scopes. Require `read:jira-user` and `read:jira-work`. Request `offline_access` only during authorization. Enable `write:jira-work` only for `JIRA_ISSUE_ACCESS=write`. The board profile `JIRA_BOARD_ACCESS=read` needs `read:board-scope:jira-software`, `read:project:jira` and `read:issue-details:jira`. Use `none` for platform-only access. Only the optional `configuration` profile adds `read:board-scope.admin:jira-software`. Existing Jira permissions still apply.
3. Install a supported Node.js LTS version 22 or later. No third-party packages are needed. For a fresh Linux installation use the commands in **README.md → Beispiel für die Bereitstellung**. The user unit requires `/usr/bin/node` and `systemd-creds --user`. Edit the non-secret service configuration before starting it. Supply the two credentials using the hidden prompts. Keep them out of source, logs, arguments and the app. In another managed environment use a secret manager with `CREDENTIALS_DIRECTORY` and run `node server.mjs`.
4. The example uses a single process listening on loopback port 18080. Set up a dedicated TLS reverse proxy using `nginx.conf.example` as a starting point. Change the hostname and certificate paths, restrict the network to the intended audience, validate with `nginx -t` and activate only after approval. Allow GET on /authorize and /callback, POST on /exchange and /refresh. Disable retries, caching, telemetry and logging of requests, cookies, response bodies and redirects. Limit request rates and POST bodies to 16 KiB. Preserve cookies, redirects and query parameters.
5. From a device on the intended network run the following command with the actual origin and configured access profile. It tests redirects and a denied callback without obtaining a token or changing Jira data.

```sh
JIRA_ORIGIN=https://login.example.org JIRA_BOARD_ACCESS=read JIRA_ISSUE_ACCESS=read node preflight.mjs
```

6. Share only the HTTPS origin. Confirm sign-in, site selection, read access, a cold start and sign-out. Jira data travels directly from the app to Atlassian. The service keeps short-lived sign-in state in memory only. Restarting it cancels pending sign-ins. Do not use multiple processes without a shared, atomic, single-use state store. Stop the example with `systemctl --user disable --now tagwerk-jira-oauth.service`. Review [Atlassian privacy requirements](https://developer.atlassian.com/cloud/jira/platform/user-privacy-developer-guide/) before distribution.
