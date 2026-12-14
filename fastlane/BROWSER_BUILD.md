# NOOP originale su TestFlight dal browser (senza Mac, senza Xcode)

Questo repository è una copia **non modificata** di [ryanbr/noop](https://github.com/ryanbr/noop). Le uniche
aggiunte sono i file che lo compilano su **GitHub Actions** e lo caricano su **TestFlight**:
`.github/workflows/noop_*.yml`, `fastlane/` e `Gemfile`. Nessun file dell'originale è cambiato.

L'app usa identificativi suoi, quindi si installa **accanto** a qualsiasi altra NOOP che hai già, con dati
separati:

| Target | Bundle ID |
|---|---|
| App iPhone | `com.<TEAMID>.nooporiginal.noop` |
| Widget / Live Activity | `com.<TEAMID>.nooporiginal.noop.widgets` |
| App Apple Watch | `com.<TEAMID>.nooporiginal.noop.watch` |
| Complicazione Watch | `com.<TEAMID>.nooporiginal.noop.watch.complications` |
| App Group | `group.com.<TEAMID>.nooporiginal.noop.staging` |

`<TEAMID>` = il tuo Team ID Apple di 10 caratteri.

> Sull'iPhone entrambe le app si chiamano **NOOP**. Collega lo strap a una sola delle due alla volta.

---

## Configurazione (una volta sola)

### 1. I 6 secret
**Settings → Secrets and variables → Actions → New repository secret**, con questi nomi esatti. Se hai già
fatto la build TestFlight di un'altra NOOP (o di Loop), sono **gli stessi valori**:

| Secret | Dove si trova |
|---|---|
| `TEAMID` | <https://developer.apple.com/account> → Membership details → Team ID |
| `FASTLANE_KEY_ID` | <https://appstoreconnect.apple.com/access/integrations/api> → Team Keys → Key ID |
| `FASTLANE_ISSUER_ID` | stessa pagina, Issuer ID in alto |
| `FASTLANE_KEY` | tutto il contenuto del file `AuthKey_XXXXXXXXXX.p8`, righe BEGIN/END comprese |
| `GH_PAT` | token GitHub classic con scope `repo` (<https://github.com/settings/tokens>) |
| `MATCH_PASSWORD` | la password che cifra il repository privato dei certificati `NOOP-Match-Secrets` |

- Chiave `.p8` persa? Creane una nuova (Team Keys → **+**, accesso **Admin**) e usa i suoi tre valori.
- `MATCH_PASSWORD` dimenticata? Aggiungi la variabile (scheda **Variables**) `MATCH_REPO` = `NOOP-Original-Match-Secrets`
  e inventa una password nuova: il workflow crea da solo quel repository privato.

### 2. Workflow "1. Validate Secrets" e "2. Add Identifiers"
Tab **Actions** → **1. Validate Secrets** → **Run workflow** → deve diventare verde ✅.
Poi **2. Add Identifiers** → **Run workflow** → verde ✅.

### 3. App Group (a mano, l'API di Apple non lo permette)
1. <https://developer.apple.com/account/resources/identifiers/list/applicationGroup> → **+** → **App Groups** →
   Description `NOOP Original`, Identifier `group.com.<TEAMID>.nooporiginal.noop.staging` → **Register**.
2. Filtro **App IDs**. Per **ognuno dei quattro** identificativi `…nooporiginal.noop` (`…noop`, `….widgets`,
   `….watch`, `….watch.complications`): aprilo → **App Groups** → **Configure** → spunta
   `group.com.<TEAMID>.nooporiginal.noop.staging` → **Continue** → **Save**.

### 4. Crea l'app su App Store Connect
<https://appstoreconnect.apple.com/apps> → **+** → **New App**:
- Platforms: **iOS**
- Name: unico su tutto l'App Store, per esempio `NOOP Original Ale` (si vede solo in TestFlight)
- Primary language: Italiano
- Bundle ID: **`com.<TEAMID>.nooporiginal.noop`**
- SKU: per esempio `noop-original`
- User Access: Full Access → **Create**

### 5. Workflow "3. Create Certificates"
**Actions** → **3. Create Certificates** → **Run workflow** → verde ✅.

### 6. La build: "4. Build NOOP"
**Actions** → **4. Build NOOP** → **Run workflow**. Circa 25–40 minuti; poi Apple elabora la build per altri
5–20 minuti.

### 7. Installa con TestFlight
1. App Store Connect → l'app → **TestFlight** → **Internal Testing** → **+** → gruppo `Io` → aggiungi te
   stesso → attiva **Automatic Distribution**.
2. Sull'iPhone apri **TestFlight** → **NOOP Original …** → **Install**.
3. Apple Watch: app **Watch** sull'iPhone → **Available Apps** → NOOP → **Install**.

---

## Build automatiche

- **Una volta al mese** (il 1°) parte da sola una build nuova: le build TestFlight scadono dopo 90 giorni.
- **A ogni push su `main`** che cambia l'app parte una build (per esempio dopo un aggiornamento dall'originale).
  Si spegne con la variabile `AUTO_BUILD_ON_PUSH` = `false`.
- Finché i secret non ci sono, le build automatiche vengono saltate senza errori.

## Se qualcosa va storto

| Messaggio | Soluzione |
|---|---|
| `The GH_PAT secret …` | Rigenera il token classic con scope `repo` e aggiorna il secret. |
| `Unable to decrypt … MATCH_PASSWORD` | Password sbagliata: rimetti quella giusta, o usa un `MATCH_REPO` nuovo (passo 1). |
| `Accept the latest Apple Developer Program License Agreement` | Accettalo su <https://developer.apple.com/account>, aspetta qualche minuto, riprova. |
| `The App Group … is not enabled on: …` | Passo 3, poi passo 5 e di nuovo passo 6. Se persiste: developer.apple.com → **Profiles** → elimina i 4 profili `match AppStore com.<TEAMID>.nooporiginal…` → passo 5 → passo 6. |
| `Could not read TestFlight builds for …` | Manca l'app su App Store Connect (passo 4) o il Bundle ID è diverso. |
| `maximum number of certificates` | Usa il repository certificati che già funziona (`MATCH_REPO` + la sua `MATCH_PASSWORD`). |
| Errore di compilazione | Scarica l'artifact **build-log** dalla pagina della run. |

## Come funziona

`fastlane/Fastfile`, lane `build_noop`: legge l'ultimo numero di build su TestFlight e usa quello +1; scrive sul
runner `Config/BundleIdSecrets.xcconfig` (già previsto e ignorato da git nell'originale) con
`BUNDLE_ID_PREFIX = com.<TEAMID>.nooporiginal` e `DEVELOPMENT_TEAM`; genera `Strand.xcodeproj` con XcodeGen da
una copia temporanea di `project.yml` che cambia solo `CURRENT_PROJECT_VERSION`; scarica certificato e profili
con match, controlla l'App Group, firma i 4 target e archivia lo schema `NOOPiOS`. La lane `release` carica
`NOOP.ipa` su TestFlight. Adattato da LoopKit/LoopWorkspace.
