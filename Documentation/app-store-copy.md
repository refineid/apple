# App Store copy

Status: the store-visible copy as `Metadata/appstore.json` carries it, which
`Scripts/apple-app-store-connect-release-manager.swift metadata` pushes. If
the two differ, the JSON is what the store shows, and the difference is a
bug in this file.

The quoted copy keeps the characters the store receives, so the Finnish and
Swedish text carries its accents and the bullets stay bullets.

Character limits:
 * name 30
 * subtitle 30
 * promotional text 170
 * description 4000.

Possessive convention across store and beta copy:
 * English uses `your` (`your identity card`, `your iPhone`, `your Mac`).
 * Finnish uses the bare form (`henkilökortti`, `kortin varmenteella`) without possessive suffixes.
 * Swedish uses the definite form (`identitetskortet`, `kortets certifikat`).

## Name

RefineID (all languages). Carried as the top-level `name` in
`Metadata/appstore.json` and pushed by
`Scripts/apple-app-store-connect-release-manager.swift app-info`.

## Subtitle (<=30 characters)
- en (English): `Authenticate and sign`
- fi (Suomi): `Tunnistaudu ja allekirjoita`
- sv (Svenska): `Identifiera och underteckna` (omits `dig` to fit the 30-character limit; `Identifiera dig och underteckna` is 31 characters)

## Promotional text (<=170 characters)
- en (English)
  - `macos`: `Sign in to e-services in Safari and sign documents with your identity card.`
  - `ios`: `Sign in to e-services in Safari and sign documents with your identity card.`
- fi (Suomi)
  - `macos`: `Kirjaudu sähköisiin palveluihin Safarissa ja allekirjoita asiakirjoja henkilökortilla.`
  - `ios`: `Kirjaudu sähköisiin palveluihin Safarissa ja allekirjoita asiakirjoja henkilökortilla.`
- sv (Svenska)
  - `macos`: `Logga in på e-tjänster i Safari och underteckna dokument med identitetskortet.`
  - `ios`: `Logga in på e-tjänster i Safari och underteckna dokument med identitetskortet.`

Each platform carries its own promotional text field. Both are quoted, so a
divergence would show.

## Beta app description (TestFlight, app-level, both platforms)

### English

```text
RefineID brings Finnish (FINEID) and Estonian (EstEID) identity cards to your Mac and iPhone.

Use iPhone NFC or a USB smart-card reader to sign in to e-services directly in Safari with the certificate on your card, and sign documents.

RefineID is open source.
```

### Suomi

```text
RefineID tuo suomalaisen (FINEID) ja virolaisen (EstEID) henkilökortin Maciin ja iPhoneen.

Käytä iPhonen NFC-lukijaa tai USB-kortinlukijaa kirjautuaksesi sähköisiin palveluihin suoraan Safarissa kortin varmenteella ja allekirjoittaaksesi asiakirjoja.

RefineID on avointa lähdekoodia.
```

### Svenska

```text
RefineID tar finländska (FINEID) och estniska (EstEID) identitetskort till Mac och iPhone.

Använd iPhone med NFC eller en USB-kortläsare för att logga in på e-tjänster direkt i Safari med kortets certifikat och underteckna dokument.

RefineID är öppen källkod.
```

## Release notes (What's New)

Platform versions carry their own release notes (`whatsNew.macos` and
`whatsNew.ios`); the manager writes them only when a live version exists.

### macOS

#### English

```text
• Universal binary for Apple Silicon and Intel Macs
• Estonian ID card support (EstEID 2018 and 2025) with Safari Web eID authentication
• Card activation, PIN code management, and document signing (PDF and ASiC-E)
```

#### Suomi

```text
• Universaali versio Apple Silicon- ja Intel-Maceille
• Viron henkilökortin tuki (EstEID 2018 ja 2025) ja Safari Web eID -tunnistautuminen
• Kortin aktivointi, tunnuslukujen hallinta ja asiakirjojen allekirjoitus (PDF ja ASiC-E)
```

#### Svenska

```text
• Universell version för Apple Silicon- och Intel-Macar
• Stöd för estniska identitetskort (EstEID 2018 och 2025) med Web eID-autentisering i Safari
• Aktivering av kort, hantering av PIN-koder och underskrift av dokument (PDF och ASiC-E)
```

### iOS

#### English

```text
• Estonian ID card support (EstEID 2018 and 2025) with Safari Web eID authentication
• Card activation and PIN code management
• Improved document handling
```

#### Suomi

```text
• Viron henkilökortin tuki (EstEID 2018 ja 2025) ja Safari Web eID -tunnistautuminen
• Kortin aktivointi ja tunnuslukujen hallinta
• Parannettu asiakirjojen käsittely
```

#### Svenska

```text
• Stöd för estniska identitetskort (EstEID 2018 och 2025) med Web eID-autentisering i Safari
• Aktivering av kort och hantering av PIN-koder
• Förbättrad dokumenthantering
```

## iOS description

Platform versions carry their own description in App Store Connect. This one
names both iPhone NFC wireless reading and USB-C smart-card readers.

### English

```text
Identity card reader and signing tool for Finnish (FINEID) and Estonian (EstEID) identity cards.

Use your iPhone as a wireless NFC card reader, or connect a USB-C smart-card reader to sign in to e-services directly in Safari with the certificate on your card, including Web eID authentication for Estonian cards.

• Sign in to online services: Authenticate to Finnish and Estonian e-services in Safari.
• Sign and verify documents: Create qualified electronic signatures and verify signed documents.
• Card and certificate management: Card activation and PIN code management.
• Privacy: No ads or tracking, open source: github.com/refineid
```

### Suomi

```text
Henkilökortinlukija ja allekirjoitustyökalu suomalaisille (FINEID) ja virolaisille (EstEID) henkilökorteille.

Käytä iPhonea langattomana NFC-kortinlukijana tai liitä USB-C-kortinlukija ja kirjaudu sähköisiin palveluihin suoraan Safarissa kortin varmenteella, mukaan lukien virolaisten korttien Web eID -tunnistautuminen.

• Kirjaudu verkkopalveluihin: Tunnistaudu suomalaisiin ja virolaisiin sähköisiin asiointipalveluihin Safarissa.
• Allekirjoita ja tarkasta asiakirjoja: Tee hyväksyttyjä sähköisiä allekirjoituksia ja tarkasta allekirjoitukset.
• Kortin ja varmenteiden hallinta: Kortin aktivointi ja tunnuslukujen hallinta.
• Yksityisyys: Ei mainoksia tai seurantaa, avointa lähdekoodia: github.com/refineid
```

### Svenska

```text
Identitetskortläsare och underskriftsverktyg för finländska (FINEID) och estniska (EstEID) identitetskort.

Använd iPhone som trådlös NFC-kortläsare eller anslut en USB-C-kortläsare och logga in på e-tjänster direkt i Safari med kortets certifikat, inklusive Web eID-autentisering för estniska kort.

• Logga in på e-tjänster: Identifiera dig i finländska och estniska e-tjänster i Safari.
• Underteckna och granska dokument: Skapa kvalificerade elektroniska underskrifter och granska dokument.
• Hantering av kort och certifikat: Aktivering av kort och hantering av PIN-koder.
• Integritet: Ingen reklam eller spårning, öppen källkod: github.com/refineid
```

## macOS description

The Mac release names no wireless phone reader: remote use through a phone is
not part of this release.

### English

```text
Identity card reader and signing tool for Finnish (FINEID) and Estonian (EstEID) identity cards.

Insert your identity card into a USB smart-card reader and sign in to e-services directly in Safari with the certificate on your card, including Web eID authentication for Estonian cards. Runs natively on both Apple Silicon and Intel Macs.

• Sign in to online services: Authenticate to Finnish and Estonian e-services in Safari.
• Sign documents: Create qualified electronic signatures in PDF and ASiC-E formats.
• Card and certificate management: Card activation and PIN code management.
• Privacy: No ads or tracking, open source: github.com/refineid
```

### Suomi

```text
Henkilökortinlukija ja allekirjoitustyökalu suomalaisille (FINEID) ja virolaisille (EstEID) henkilökorteille.

Aseta henkilökortti USB-kortinlukijaan ja kirjaudu sähköisiin palveluihin suoraan Safarissa kortin varmenteella, mukaan lukien virolaisten korttien Web eID -tunnistautuminen. Toimii natiivisti sekä Apple Silicon- että Intel-Maceissa.

• Kirjaudu verkkopalveluihin: Tunnistaudu suomalaisiin ja virolaisiin sähköisiin asiointipalveluihin Safarissa.
• Allekirjoita asiakirjoja: Tee hyväksyttyjä sähköisiä allekirjoituksia PDF- ja ASiC-E-muodoissa.
• Kortin ja varmenteiden hallinta: Kortin aktivointi ja tunnuslukujen hallinta.
• Yksityisyys: Ei mainoksia tai seurantaa, avointa lähdekoodia: github.com/refineid
```

### Svenska

```text
Identitetskortläsare och underskriftsverktyg för finländska (FINEID) och estniska (EstEID) identitetskort.

Sätt identitetskortet i en USB-kortläsare och logga in på e-tjänster direkt i Safari med kortets certifikat, inklusive Web eID-autentisering för estniska kort. Körs nativt på både Apple Silicon- och Intel-Macar.

• Logga in på e-tjänster: Identifiera dig i finländska och estniska e-tjänster i Safari.
• Underteckna dokument: Skapa kvalificerade elektroniska underskrifter i PDF- och ASiC-E-format.
• Hantering av kort och certifikat: Aktivering av kort och hantering av PIN-koder.
• Integritet: Ingen reklam eller spårning, öppen källkod: github.com/refineid
```

## Keywords
- en (English): `identity card`
- fi (Suomi): `henkilökortti`
- sv (Svenska): `identitetskort`

## App Store Connect fields

The web-form values, so the record is filled from one reviewed place.
All are public; none is a secret.

- **Support URL:** `https://www.refineid.fi/`
- **Marketing URL:** `https://www.refineid.fi/`
- **Privacy Policy URL**, per localization:
  - en: `https://www.refineid.fi/privacy-policy/`
  - fi: `https://www.refineid.fi/tietosuojaseloste/`
  - sv: `https://www.refineid.fi/integritetspolicy/`
- **Copyright:** `2026 Petri Koistinen`

### App Review / Beta App Review contact

- **Name:** Petri Koistinen
- **Email:** `petri.koistinen@refineid.fi`
- **Phone:** `+358449564098`

Not `iki.fi`: the review contact is the business address, the same one
the privacy pages and `security.txt` publish.
