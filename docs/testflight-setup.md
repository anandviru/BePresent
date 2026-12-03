# Setting up TestFlight uploads from GitHub

Every merge into `main` now builds BePresent on a GitHub Mac, signs it, and
uploads it to TestFlight for internal testing. GitHub needs five secrets to do
that. You add them once, and everything below works from Windows in a web
browser, plus a few commands in Git Bash for the certificate.

Never paste these values into a chat, an issue, or a commit. They only go into
GitHub's secrets page.

## Step 1: Create an App Store Connect API key (3 secrets)

1. Go to [App Store Connect](https://appstoreconnect.apple.com) and sign in.
2. Open **Users and Access**, then the **Integrations** tab, then
   **App Store Connect API** on the left, then **Team Keys**.
   (If you have never used it, click **Request Access** first and accept.)
3. Click the **+** button. Name it `GitHub Actions` and pick the
   **App Manager** access level. Click **Generate**.
4. On that page, note two values:
   - **Issuer ID**, shown above the list of keys. This is `ASC_ISSUER_ID`.
   - **Key ID** in your new key's row. This is `ASC_KEY_ID`.
5. Click **Download** next to the key. You get a file named like
   `AuthKey_ABC123XYZ.p8`. Apple lets you download it **only once**, so keep it
   somewhere safe. Its contents are `ASC_PRIVATE_KEY`.

## Step 2: Get a distribution certificate (2 secrets)

GitHub needs an **Apple Distribution** certificate together with its private
key, packed in a `.p12` file with a password.

**Shortcut:** if you already have a `.p12` file for the "BePresent
Distribution" certificate (for example, one you downloaded from Codemagic when
it was created), skip to 2d.

Otherwise, make a new one. You need **Git Bash**, which comes with
[Git for Windows](https://git-scm.com/download/win).

### 2a. Make a private key and a request file

Open Git Bash and paste these lines:

```bash
mkdir -p ~/bepresent-signing && cd ~/bepresent-signing
openssl genrsa -out dist.key 2048
MSYS_NO_PATHCONV=1 openssl req -new -key dist.key -out dist.csr -subj "/CN=BePresent GitHub Actions"
```

The `MSYS_NO_PATHCONV=1` part stops Git Bash from turning `/CN=...` into a
Windows folder path. This makes `dist.key` (keep it secret) and `dist.csr` in
`C:\Users\<you>\bepresent-signing`.

### 2b. Ask Apple for the certificate

1. Go to [Certificates](https://developer.apple.com/account/resources/certificates/list)
   on the Apple Developer site.
2. Click **+**, choose **Apple Distribution**, and click **Continue**.
3. Upload `dist.csr` from the folder above. Click **Continue**, then
   **Download**. You get `distribution.cer` in your Downloads folder.

If Apple says you have reached the limit of distribution certificates, revoke
one you no longer use. Revoking the one Codemagic uses will stop Codemagic
builds.

### 2c. Turn it into a .p12 file

Back in Git Bash, in the same folder, run the lines below. Replace
`CHOOSE-A-PASSWORD` with a password you make up. That password is
`DIST_CERT_PASSWORD`.

```bash
cp ~/Downloads/distribution.cer .
openssl x509 -inform DER -in distribution.cer -out dist.pem
openssl pkcs12 -export -legacy -inkey dist.key -in dist.pem -out dist.p12 -passout pass:CHOOSE-A-PASSWORD
```

If `-legacy` gives an "unknown option" error, run the last line again without
`-legacy`.

### 2d. Turn the .p12 into text GitHub can store

```bash
base64 -w 0 dist.p12 > dist.p12.txt
```

The contents of `dist.p12.txt` are `DIST_CERT_P12_BASE64`.

### 2e. Point the two profiles at the new certificate

Skip this if you used the shortcut with the existing Codemagic certificate.

1. Go to [Profiles](https://developer.apple.com/account/resources/profiles/list).
2. Click **BePresent App Store Screen Time**, then **Edit**.
3. Tick the new certificate (it has today's date), click **Save**.
   You do not need to download it.
4. Do the same for **BePresent Report App Store Screen Time**.

The workflow finds these two profiles by those exact names. If you ever rename
them, tell Claude so the names in the repo can be updated.

## Step 3: Add the secrets to GitHub

1. Open the repository on GitHub, then **Settings** > **Secrets and variables**
   > **Actions**.
2. For each row below, click **New repository secret**, type the name exactly,
   paste the value, and click **Add secret**.

| Name | Value |
| --- | --- |
| `ASC_KEY_ID` | Key ID from step 1 |
| `ASC_ISSUER_ID` | Issuer ID from step 1 |
| `ASC_PRIVATE_KEY` | Open the `.p8` file in Notepad and copy everything, including the `BEGIN` and `END` lines |
| `DIST_CERT_P12_BASE64` | Open `dist.p12.txt` in Notepad and copy everything |
| `DIST_CERT_PASSWORD` | The password from step 2c |

## Step 4: Try it

Once the pull request that added this is merged, the **TestFlight** workflow
runs by itself. You can also run it any time from the **Actions** tab:
pick **TestFlight** on the left, then **Run workflow**.

When it finishes, the build shows up in App Store Connect under **TestFlight**
after Apple processes it, usually within 5 to 30 minutes. Builds are marked for
internal testing only.

If a run fails, open it in the Actions tab. The first red step says what is
missing, and the run keeps its logs under **Artifacts**.

## Afterwards

Keep the `bepresent-signing` folder and the `.p8` file somewhere private (a
password manager works), or delete them. GitHub keeps its own copy of the
secrets. Apple Distribution certificates last one year; when it expires, repeat
step 2 and update the two `DIST_CERT_` secrets.
