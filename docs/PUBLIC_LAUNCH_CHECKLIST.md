# Public Launch & Google OAuth Verification Checklist

> **Goal:** Make **Takt** (`Aetios2009/takt-calendar`) publicly installable for any Google user at **$0** cost (free Google Sensitive-Scope Verification — **no CASA audit required**).

---

## 1. Automated Infrastructure Status

- **Public GitHub Repo:** `https://github.com/Aetios2009/takt-calendar` (`PUBLIC`, homepage set)
- **Static Website (GitHub Pages):**
  - Home: `https://aetios2009.github.io/takt-calendar/`
  - Privacy Policy (Limited Use): `https://aetios2009.github.io/takt-calendar/privacy.html`
  - Terms of Service: `https://aetios2009.github.io/takt-calendar/terms.html`
  - Support: `https://aetios2009.github.io/takt-calendar/support.html`
- **Public Homebrew Tap:** `https://github.com/Aetios2009/homebrew-tap` (`Casks/takt.rb`, currently seeded at `v0.5.0` until `v1.0.0` ships)
- **Release Workflow:** `.github/workflows/release.yml` injects optional GitHub Actions secrets into `dist/Takt.app/Contents/Info.plist` right before ad-hoc signing:
  - `TAKTGoogleOAuthClientID` (from `secrets.GOOGLE_OAUTH_CLIENT_ID`)
  - `TAKTGoogleOAuthClientSecret` (from `secrets.GOOGLE_OAUTH_CLIENT_SECRET`)

### Stage 2 Wiring Note (5 Lines — Owned by App Dev Track)
To pick up the CI-injected built-in client automatically when no BYO `client_secret_*.json` is imported:
```swift
let clientId = Bundle.main.object(forInfoDictionaryKey: "TAKTGoogleOAuthClientID") as? String
let clientSecret = Bundle.main.object(forInfoDictionaryKey: "TAKTGoogleOAuthClientSecret") as? String
```
Ignore empty strings and fall back to the BYO flow when absent.

---

## 2. Create a Fresh Clean Google Desktop OAuth Client

Do **not** reuse any local testing client. Create a dedicated public-release client in Google Cloud Console:

1. Open [Google Cloud Console](https://console.cloud.google.com/) and create (or select) your production project (e.g., `takt-calendar`).
2. Enable **Google Calendar API** (`APIs & Services → Library → Google Calendar API → Enable`).
3. Go to **Google Auth Platform → Clients → Create Client**:
   - **Application type:** `Desktop app`
   - **Name:** `Takt macOS`
   - **Use this client for an AI-powered agent:** **UNCHECKED** *(important — Takt is a local calendar client, not an AI agent)*
4. Copy the generated **Client ID** and **Client Secret** directly into GitHub Actions Secrets (never commit them to git or paste them in chat).

---

## 3. Store GitHub Actions Secrets

Run these locally in your terminal (each command prompts without echoing or saving secrets to shell history), or add them in **GitHub → Repo Settings → Secrets and variables → Actions**:

```bash
gh secret set GOOGLE_OAUTH_CLIENT_ID -R Aetios2009/takt-calendar
gh secret set GOOGLE_OAUTH_CLIENT_SECRET -R Aetios2009/takt-calendar
gh secret set HOMEBREW_TAP_TOKEN -R Aetios2009/takt-calendar
```

### Creating `HOMEBREW_TAP_TOKEN` (for automated Cask PRs on release)
1. Go to **GitHub → Settings → Developer settings → Personal access tokens → Fine-grained tokens → Generate new token**.
2. **Resource owner:** `Aetios2009`
3. **Repository access:** *Only select repositories* → `Aetios2009/homebrew-tap`
4. **Permissions:**
   - **Contents:** Read and write
   - **Pull requests:** Read and write
5. Store the token via `gh secret set HOMEBREW_TAP_TOKEN -R Aetios2009/takt-calendar`.

---

## 4. Google Auth Platform — Branding Fields (Copy-Paste)

In **Google Cloud Console → Google Auth Platform → Branding**:

| Field | Exact Value |
| :--- | :--- |
| **App name** | `Takt` |
| **User support email** | *(your Google email)* |
| **App logo** | Export `assets/icon.svg` to a `120 × 120 px` PNG (<= 1 MB) |
| **Application home page** | `https://aetios2009.github.io/takt-calendar/` |
| **Application privacy policy link** | `https://aetios2009.github.io/takt-calendar/privacy.html` |
| **Application terms of service link** | `https://aetios2009.github.io/takt-calendar/terms.html` |
| **Authorized domain** | `github.io` |
| **Developer contact information** | *(your Google email)* |

> **Domain Verification Tip:** Verify `https://aetios2009.github.io/takt-calendar/` in [Google Search Console](https://search.google.com/search-console) using the **HTML tag** method (add the `<meta name="google-site-verification" ...>` tag to `site/index.html` and push to `main`). That confirms ownership of your GitHub Pages site without buying a custom domain.

---

## 5. Google Auth Platform — Audience & Data Access Scopes

1. **Audience:**
   - Set **User type** to **External**.
   - Click **Publish App** (moves from *Testing* to *Production* so refresh tokens do not expire every 7 days).
2. **Data Access → Add or remove scopes** (add **only** these 5 scopes):
   - `openid` *(non-sensitive)*
   - `https://www.googleapis.com/auth/userinfo.email` *(non-sensitive)*
   - `https://www.googleapis.com/auth/userinfo.profile` *(non-sensitive)*
   - `https://www.googleapis.com/auth/calendar.events` *(sensitive)*
   - `https://www.googleapis.com/auth/calendar.calendarlist.readonly` *(sensitive)*

### Copy-Paste Scope Justifications (Verification Center)

- **`https://www.googleapis.com/auth/calendar.events`**
  > Takt is a local-first native macOS calendar client. It requires `calendar.events` so users can view, create, edit, and delete their Google Calendar events (including recurring events, attendees, reminders, and Google Meet links) directly from their Mac. All data is synced directly from Google to a local SQLite database on the user's device; Takt has no backend servers, no analytics, and never shares data with third parties.

- **`https://www.googleapis.com/auth/calendar.calendarlist.readonly`**
  > Takt uses `calendar.calendarlist.readonly` solely to fetch the user's list of Google calendars along with their display titles, colors, time zones, and access roles (`owner`/`writer`/`reader`) so users can toggle calendar visibility and view events accurately in the sidebar. Takt uses this narrower read-only scope instead of full `calendar` access because it does not create, modify, or delete calendars or ACL settings.

---

## 6. 60-Second Unlisted YouTube Demo Video Script

Record **in English** on macOS once `v1.0.0` is built (Screen recording at 1080p, no background music, mouse cursor visible, browser URL bar fully visible during OAuth):

1. **`0:00 – 0:08` · Launch Takt**
   - Open `Takt.app` showing the Welcome screen (or `Settings → Accounts`).
   - Briefly state (voiceover or caption): *"Takt is a free, open-source, local-first macOS calendar with no backend servers."*
2. **`0:08 – 0:22` · OAuth Consent Screen & Scopes**
   - Click **Connect Google Calendar**.
   - In the browser, **pause 2–3 seconds with the full URL bar visible** so Google reviewers can verify `client_id` matches your Desktop client and `scope` lists only the requested scopes.
   - Scroll slowly over the English consent screen showing `Takt` and the Google Calendar permissions.
   - Click **Continue / Allow**.
3. **`0:22 – 0:34` · Calendar List & Events Sync**
   - Browser shows *"Signed in to Takt"* confirmation and focus returns to Takt.
   - Show the Left Sidebar populated with your Google calendars (`calendar.calendarlist.readonly`) and the time grid displaying synced events (`calendar.events`).
4. **`0:34 – 0:48` · Two-Way Event Write**
   - Create a quick test event inside Takt (e.g., *"Takt Verification Test"*), wait a moment for sync, then switch to `calendar.google.com` in the browser to show it appeared.
   - Delete that event in Takt (or edit its title) and show the update reflected in Google Calendar Web.
5. **`0:48 – 0:58` · Privacy & Disconnect**
   - Open **Takt → Settings → Accounts** showing the connected account email/name (`userinfo.email`, `userinfo.profile`) and click **Sign Out** to demonstrate clean local data & token removal.

Upload to YouTube as **Unlisted** (not Private), paste the URL into the Google Auth Platform **Verification Center**, and click **Submit for Verification**.

---

## 7. Pre-Submission Sanity Check

- [ ] `https://aetios2009.github.io/takt-calendar/` returns HTTP 200
- [ ] `https://aetios2009.github.io/takt-calendar/privacy.html` returns HTTP 200 and includes the Limited Use disclosure
- [ ] `https://aetios2009.github.io/takt-calendar/terms.html` returns HTTP 200
- [ ] `site/index.html` schematic preview replaced with real `v1.0.0` `Takt Dark` Retina screenshot (and linked in `README.md`)
- [ ] `GOOGLE_OAUTH_CLIENT_ID`, `GOOGLE_OAUTH_CLIENT_SECRET`, and `HOMEBREW_TAP_TOKEN` set in GitHub Actions Secrets
- [ ] Tag `v1.0.0` pushed → verify GitHub Release assets (`.dmg`, `.zip`, `checksums.sha256`) and automated PR merged in `Aetios2009/homebrew-tap`
- [ ] Google Verification Center submitted (`$0`, Sensitive scopes only — no CASA audit)
