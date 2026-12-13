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
RefineID brings the Finnish identity card to your Mac and iPhone.

Use iPhone NFC or a USB smart-card reader to sign in to e-services directly in Safari with the certificate on your card, and sign documents.

RefineID is open source.
```

### Suomi

```text
RefineID tuo suomalaisen henkilökortin Maciin ja iPhoneen.

Käytä iPhonen NFC-lukijaa tai USB-kortinlukijaa kirjautuaksesi sähköisiin palveluihin suoraan Safarissa kortin varmenteella ja allekirjoittaaksesi asiakirjoja.

RefineID on avointa lähdekoodia.
```

### Svenska

```text
RefineID tar det finländska identitetskortet till Mac och iPhone.

Använd iPhone med NFC eller en USB-kortläsare för att logga in på e-tjänster direkt i Safari med kortets certifikat och underteckna dokument.

RefineID är öppen källkod.
```

## Release notes (What's New)

### English

```text
• Card activation and PIN code management
• Improved document handling
```

### Suomi

```text
• Kortin aktivointi ja tunnuslukujen hallinta
• Parannettu asiakirjojen käsittely
```

### Svenska

```text
• Aktivering av kort och hantering av PIN-koder
• Förbättrad dokumenthantering
```

One string per localization, shared by both platforms; the manager writes it
only when a live version exists.

## iOS description

Platform versions carry their own description in App Store Connect. This one
names both iPhone NFC wireless reading and USB-C smart-card readers.

### English

```text
Identity card reader and signing tool.

Use your iPhone as a wireless NFC card reader, or connect a USB-C smart-card reader to sign in to e-services directly in Safari with the certificate on your card.

• Sign in to online services: Authenticate to e-services.
• Sign and verify documents: Create a qualified electronic signature and verify signed documents.
• Card and certificate management: Card activation and PIN code management.
• Privacy: No ads or tracking, open source: github.com/refineid
```

### Suomi

```text
Henkilökortinlukija ja allekirjoitustyökalu.

Käytä iPhonea langattomana NFC-kortinlukijana tai liitä USB-C-kortinlukija ja kirjaudu sähköisiin palveluihin suoraan Safarissa kortin varmenteella.

• Kirjaudu verkkopalveluihin: Tunnistaudu sähköisiin asiointipalveluihin.
• Allekirjoita ja tarkasta asiakirjoja: Tee asiakirjoihin hyväksytty sähköinen allekirjoitus ja tarkasta allekirjoitukset.
• Kortin ja varmenteiden hallinta: Kortin aktivointi ja tunnuslukujen hallinta.
• Yksityisyys: Ei mainoksia tai seurantaa, avointa lähdekoodia: github.com/refineid
```

### Svenska

```text
Identitetskortläsare och underskriftsverktyg.

Använd iPhone som trådlös NFC-kortläsare eller anslut en USB-C-kortläsare och logga in på e-tjänster direkt i Safari med kortets certifikat.

• Logga in på e-tjänster: Identifiera dig i e-tjänster.
• Underteckna och granska dokument: Skapa en kvalificerad elektronisk underskrift och granska dokument.
• Hantering av kort och certifikat: Aktivering av kort och hantering av PIN-koder.
• Integritet: Ingen reklam eller spårning, öppen källkod: github.com/refineid
```

## macOS description

The Mac release names no wireless phone reader: remote use through a phone is
not part of this release.

### English

```text
Identity card reader and signing tool.

Insert your identity card into a USB smart-card reader and sign in to e-services directly in Safari with the certificate on your card.

• Sign in to online services: Authenticate to e-services.
• Sign documents: Create a qualified electronic signature.
• Card and certificate management: Card activation and PIN code management.
• Privacy: No ads or tracking, open source: github.com/refineid
```

### Suomi

```text
Henkilökortinlukija ja allekirjoitustyökalu.

Aseta henkilökortti USB-kortinlukijaan ja kirjaudu sähköisiin palveluihin suoraan Safarissa kortin varmenteella.

• Kirjaudu verkkopalveluihin: Tunnistaudu sähköisiin asiointipalveluihin.
• Allekirjoita asiakirjoja: Tee asiakirjoihin hyväksytty sähköinen allekirjoitus.
• Kortin ja varmenteiden hallinta: Kortin aktivointi ja tunnuslukujen hallinta.
• Yksityisyys: Ei mainoksia tai seurantaa, avointa lähdekoodia: github.com/refineid
```

### Svenska

```text
Identitetskortläsare och underskriftsverktyg.

Sätt identitetskortet i en USB-kortläsare och logga in på e-tjänster direkt i Safari med kortets certifikat.

• Logga in på e-tjänster: Identifiera dig i e-tjänster.
• Underteckna dokument: Skapa en kvalificerad elektronisk underskrift.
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
