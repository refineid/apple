# RefineID interface design

A person should be able to look at the screen and know what to do next.
If the next step happens away from the screen, say what to do.
If a control needs a sentence explaining how to use it, change the control.
Keep the words that change a decision.

Before changing the interface, read [what to consider](ux-redesign.md).

## One instruction at a time

The [Mac identity line](../../Sources/App/IdentityStateView.swift) is the
model. With no reader attached, one line is enough.

> Connect a card reader.

When the reader appears, replace that line with “Insert the card into the
reader.” Once the identity is ready, show the holder’s name. Each action
changes the same line. Nothing to dismiss.

## Show actions only when they apply

Offer only tasks the person can start now. Apply the same rule to
buttons, menus, drop areas and the words on them.

Keep the [iPhone and iPad home commands](ios.md#setting-a-card-up) in
the same order and dim temporarily unavailable actions. **Card** opens
the next applicable task directly when setup or activation is needed.
Websites initiate login. Verification is independent of the card.

### PIN management

PINs belong to a card. With no reader or an empty reader, leave PIN
management off the screen and out of VoiceOver. Even a greyed-out key
would make someone wonder how to enable it.

On the Mac, the [PIN Codes key](../../Sources/App/PinCodesButton.swift)
appears beside the local card’s identity. Remove the key when the card
leaves the reader. A FINEID awaiting activation offers activation alone.

### Document signing

On the Mac, with no card or paired phone available to sign, omit **Sign**, the format
selector and the signature PIN field. Leave out the invitation to sign, too.
There is no need to explain that signing is unavailable.

If verification is available, the [Mac drop area](../../Sources/App/SignDropInvitation.swift)
has one job.

> Drop documents here to verify them.

Otherwise, omit the empty drop area. If the card is removed after files
are selected, [keep the files listed](../../Sources/App/StatusDocumentControls.swift)
and remove the signing controls. The pile, its order and the chosen format
belong to the window. Keep Add, Remove and Clear usable while a paired phone
switches between NFC and USB. A file chooser opened before the switch can
still return its files. Freeze edits during a signature or stamp read.
When saving separate PDFs, remove only the sources whose outputs were written.

The [phone's identity](rapp.md) and its permission to sign are separate.
A phone can keep offering the same identity while it checks signing on a
new reader. Only a confirmed signing offer brings Sign back. The next
signature needs a new user action and a certificate selection bound to
the current offer.

## When the document tells us the task

On iPhone and iPad, home is **Matkustustiedot** once a document is open.
Show the verified portrait, handwritten signature when available, holder
name and fields together. Keep the action bar in place. Opening **Kortti**
and returning must preserve the read. Offer **Matkustustiedot** in that
menu only to start a standalone scan or choose a source.

A passport alone on the reader's pad opens directly. Ask for the CAN on
the device reading the document. Use the same secure field as setup.
The last digit starts the read. Lifting the passport clears the result.

A passport has no sign-in, signing or PIN management actions. For an
eligible identity card in the reader, offer the CAN field inline without
opening the keyboard. Leave authentication and signing available. A card
without a travel application shows its name alone.

## Pairing on Mac

The [Mac pairing prompt](../../Sources/App/RemotePairingPromptView.swift)
can be the first thing a person sees, even with a card reader attached.
Keep **Puhelimen yhdistämiskoodi:** and the three pairs of boxes on one
row. The row stays the same height when switching from the reader prompt.
Mirror the layout in right-to-left languages. Keep the code in phone order.
While a submitted code is in flight, keep the boxes and show
**Yhdistetään puhelimeen.** with the progress indicator after that
sentence. If the previous phone forgot this computer, that notice leaves
the row for the same time. The later connecting line names the phone and
uses the same word, **puhelin**.

If no phone is found, show **Puhelinta ei löytynyt.** below the code.
Keep the code available for another try. Only mark the boxes red and
shake them when every phone tried refused the code.

## Pairing on iPad

**Yhdistä puhelin** becomes the field, in the same place. The phone shows
three pairs of characters. The iPad shows three pairs of empty boxes.

```text
             □ □   □ □   □ □
```

The shape tells you what fits. Matching the spacing lets you copy one pair
at a time. An example looks like a real code. Dots look like an existing
secret. Leave all six boxes empty and focus the first one.

- Centre the row on the same axis as the button it replaces. Give it room
  to type at narrow widths and with the keyboard open.
- Make the row one labelled field for typing, deleting, pasting and VoiceOver.
  Submit once when the sixth character arrives. Reject an ambiguous paste.
- Leave **Tarkasta asiakirja** available. There is no separate pairing
  screen to dismiss. Omit the example, instructions and extra buttons.
- Show **Yhdistetään puhelimeen** in place of the boxes only while
  processing a submitted code. Keep verification available throughout.
  A spinner alone leaves the person guessing. On refusal, return focus
  to an empty field and put the reason next to it. If access to the local
  network is denied, offer the route to Settings.

See [the iPad setup actions](../../Sources/App/CardCredentialsView+RemoteReader.swift)
and [the shared field](../../Sources/App/CodeBoxesField.swift).

## Waiting for a name

A saved pairing tells us which phone to ask. Give it three seconds to
reconnect quietly before offering pairing again. Forgetting an identity
closes the session before the pairing disappears. Keep that gap quiet
too, then offer pairing immediately. Show the identity heading
and the name together once the phone supplies the identity. Omit the
“Person” label and question mark while reconnecting. Show a request to
place the card as soon as the phone asks for it.

An open session can provide a travel scan without a login identity.
Observe the phone's status before checking the live scanner binding.
The first status can arrive after the iPad toolbar or Mac travel window
opens. A remembered pairing alone cannot offer a scan.
Never offer pairing again just
because the certificate is still loading. If CryptoTokenKit repeatedly
fails to publish the identity through both quick retries, ask the holder
to close and reopen RefineID on the iPad. A card change, disconnect or
successful publication clears that advice. A failed phone read alone
never calls for restarting the app. When a certificate is rejected or has
no usable name, **Pair another phone** remains available.

## What belongs on the screen

| Situation | What the person needs | Design consequence |
| --- | --- | --- |
| iPad without a reader or phone | Pair a phone or verify a document | Offer both directly. Verification works without a card. |
| iPad with a passport alone on the pad | Read travel data | Open **Matkustustiedot** and ask for the CAN. |
| iPad with a travel-capable identity card | Show travel data on home | Offer the CAN field inline when the insertion has no stored CAN. |
| iPhone waiting for the card | Know where to hold it | Give the physical cue at the moment it helps. Remove it when the card responds. |
| Mac with a usable card | Recognise the identity | Show the holder's name once. A “Person” caption adds nothing. |
| FINEID awaiting activation | Activate the card | Offer activation alone for the identity. Withhold certificates and PIN operations. Reading a travel document remains independent. |
| Website asking to sign in | Decide whether this is the expected request | Show the origin and purpose together. Keep a clear way to decline before using a credential. |
| Document ready for signing | Check what will be signed | Identify the file or batch where approval happens. Keep signing distinct from signing in. |

A shared design follows the same decisions on each device. The
[iPhone can read a card directly](../../Sources/App/SetupActionsView.swift).
The [iPad reader menu](../../Sources/App/ReaderIdentityRootView.swift)
depends on the document actually present. Copying all the iPhone actions
to an empty iPad would ask for credentials before the person has a use for them.

## Who needs the result?

When Safari reports that Web eID is off, offer **Enable Web eID in Safari…**
for a ready Estonian identity. This opens the extension settings. A paired
phone supplies an authentication certificate. Its
[issuer name](https://www.id.ee/wp-content/uploads/2025/11/25.10-ubuntu-nginx-web-services-ssl-configuration.pdf#page=18)
is a hint for this button only. Hide it when the offer expires or the
phone disconnects, even if the name is still visible.

For a single published phone identity, keep Safari visible on iPad. Show
the website on the unlocked phone where the person enters PIN 1. Let
the website show the result.

When the browser needs the app to choose an identity, follow the sign-in
from Safari to RefineID and back.

1. **Before approval** a paired phone may be waking up. Wait quietly.
   If no eligible identity is available, return the failure to Safari.
   Once delivered, the website owns the result. A second warning in
   RefineID would ask the person to dismiss a problem they cannot fix there.
2. **At approval** the site initiated the request. The person must recognise
   it and be able to refuse. Never switch phones or replay a credential
   operation after approval.
3. **When RefineID needs a decision** keep the reason beside the relevant
   control. A PIN warning must say which credential is at risk. If delivery
   to Safari fails, say so in RefineID. Silence would imply the handoff worked.

## Open design questions

- Can a first-time Mac user find **Etäkäyttö** on the phone from the
  pairing code label alone?
- The [Web eID status sheet](../../Sources/App/IOSWebEidSheetView.swift)
  repeats the title in the navigation bar and body. Keep one title and
  use the remaining space for the result.

## Review a change

Give someone a task without describing the steps. Watch their first tap.
Can they tell what is editable, what will happen and whose request it is?
If they cannot tell where to type, improve the field. If they need to do
something on another device, name that action when it becomes possible.

Remove the card. Which actions still make sense? Check the controls,
drop invitations and VoiceOver announcements.

Check empty, partial, waiting, refused and completed states. Try a narrow
window, large text, VoiceOver and a hardware keyboard. Check the longest
labels in Finnish, Swedish, Estonian and English. Use synthetic data for
examples and screenshots.

## Shared rules

- **Show the result.** Show the identity or signed document once. Keep
  routine discovery and retries quiet. A control may indicate that it is
  busy while a person waits for the action they chose.
- **Decide before drawing.** Wait for the card kind, activation scheme and
  counters before offering actions that depend on them. Never show a
  provisional action that the card might forbid.
- **Name the control.** Give it a VoiceOver label. Keep protocol acronyms
  out of controls. Use explicit row values such as “None” or “Unproven”.
  An empty field invites input. An empty result leaves a question.
- **Ask once.** A chosen action needs no generic confirmation. Cancelling
  the Mac save panel after signing discards unwritten signatures immediately
  (`SignDocumentModel+Discard.swift`). Preserve explicit consent for incoming
  requests. Where iOS requires confirmation, use `.alert`. The
  `.confirmationDialog` popover can lose Cancel and anchor incorrectly.
- **Recover automatically when safe.** Let connection back-offs expire
  without a Resume button. Never automatically repeat a PIN attempt or
  signature.
- **Red and orange mean errors.** Only an error takes red or orange. Normal
  states, off among them, never do: they take the secondary text color, or
  green for a working connection. Color never carries meaning that the
  screen does not also state in text or shape, such as a line of text, a
  tooltip, an accessibility value or a different symbol. On iPhone and
  iPad, a removal button takes the platform's destructive red, as iOS
  lists do: it is a control, not a state.
- **The eye shows the state.** A secret field's eye is closed while the
  digits are hidden, which is how every field starts, and open while they
  show. Clicking it opens or closes it.
- **Sentences end with a period.** An instruction or message shown as a
  full sentence ends with a period in every language, for example "Take
  the card off the reader.". Buttons, menu items, titles, headers, field
  labels, row values and accessibility labels do not.
- **Six-box code entry.** Use `CodeBoxesField` for pairing and for the
  Mac and iPad reader CAN. On iPhone and iPad, center **Pairing code**
  above one glass field containing three pairs. A CAN uses one row of
  six digits. Each field has one VoiceOver label and submits on completion.
- **The iPhone's setup credential.** Personal cards use `"Card Access Number
  (CAN)"` (six digits, hidden unless revealed, with on-device QR scanning).
  Local NFC travel reads and paired requests use this same field. The
  sixth digit starts the read. A primed passport stays available while
  its details are open and the same antenna is selected.
  When Organization Card mode is enabled in Settings
  (`FEATURE_ORGANIZATION_CARD`), setup prompts for PIN 1 instead of a CAN.
  PIN 1 is never stored or shown as a card access number.
- **Device names.** See [rapp.md](rapp.md) for `RappLocalName` formatting,
  `Scripts/generate-device-models.py` model fallbacks, and the
  `readsUserAssignedDeviceName` switch.

## Language and credentials

- **Finnish vocabulary.** Pairing is *yhdistäminen*, and its code is the
  *yhdistämiskoodi*. *Paritus*, *pariliitos* and *laitepari* are not used.
  Revocation-list evidence is labelled *sulkulista*; a revoked state is
  *mitätöity* and its time the *mitätöintiaika*.
  Verifying a document is *tarkastaa* ("Tarkasta…", "Tarkastetaan",
  *tarkastus*); *todentaa* is kept for authentication. The trusted lists
  take the eIDAS term (Regulation (EU) No 910/2014 Article 22):
  *EU:n luotetut luettelot*, in Swedish *EU:s förteckningar över
  betrodda tjänsteleverantörer*, in Estonian *ELi usaldusnimekirjad*, in
  English *EU trusted lists*.
  The signing shape is named by its format alone, "PDF" and "ASiC-E", on
  either platform; no locale translates a description of the choice. Where
  prose needs the Finnish word for the ASiC-E result it is *kuori* in the
  illative (*kuoreen*), as in *laitetaan asiakirjat kuoreen*; the essive
  *kuorena*, *kirjekuori*, *paketti*, *säiliö* and *kontti* are not used.
  Estonian user text says *ümbrik*, and the technical word stays in
  engineering prose.
- **PIN names.** The codes take DVV's names: the basic PIN is PIN 1
  and the signature PIN is PIN 2. Every user-facing name of a PIN, in
  a field label, a heading, a button or a message, is the full name
  with its number and no parentheses, in one vocabulary across every
  RefineID app: "Basic PIN 1" and "Signature PIN 2", so "Current Basic
  PIN 1", "New Basic PIN 1", "Basic PIN 1 again", "Change Basic PIN 1",
  "Reset Signature PIN 2", "Enter Basic PIN 1". The number is always
  written with a space. Finnish takes DVV's own words (dvv.fi,
  PIN-tunnuslukujen hallinta), *perustunnusluku 1* and
  *allekirjoitustunnusluku 2*, capitalised only at the start of a
  label: "Nykyinen perustunnusluku 1", "Uusi perustunnusluku 1",
  "Perustunnusluku 1 uudelleen", "Vaihda perustunnusluku 1", "Syötä
  perustunnusluku 1". Swedish takes *grund PIN 1*, the preferred term
  of the Finnish public-sector Certification vocabulary
  (sanastot.suomi.fi, concept "basic PIN"), and DVV's *signaturkod 2*
  (dvv.fi/sv, hantering av PIN-koder): "Nuvarande grund PIN 1", "Ny
  grund PIN 1", "Grund PIN 1 igen", "Byt grund PIN 1", "Ange grund
  PIN 1". Estonian takes *põhi-PIN 1*, *allkirja-PIN 2* and
  *aktiveerimis-PIN*, capitalised only at the start of a label:
  "Praegune põhi-PIN 1", "Uus põhi-PIN 1", "Põhi-PIN 1 uuesti",
  "Muuda põhi-PIN 1", "Sisesta põhi-PIN 1", "Lähtesta allkirja-PIN 2".
  The reasons: for Finnish and Swedish, they are the issuer's own words; Kielitoimisto
  needs no compound hyphen when the full word is written out, so the
  number simply follows the name; and a number in parentheses reads
  badly in a field label. Not used: "PIN 1 (basic)", "Basic PIN
  (PIN 1)", "Signing PIN", "Perus-PIN", "grundkod", "grundläggande
  kod", "Bas-PIN", a bare "PIN 1" or "PIN 2" in prose of any language,
  and any number in parentheses. The full name goes into every sentence
  a holder reads too: status lines ("Basic PIN 1 changed."), attempt
  counters, confirmations ("Confirm Basic PIN 1 change?"), refusals and
  help text, declined in Finnish as the sentence needs
  ("perustunnusluvun 1 vaihto", "allekirjoitustunnuslukua 2 ei asetettu").
  The PUK is "PUK" in every language. The card-management tabs are the
  one exception: they read "Change PIN 1" (Finnish "Vaihda PIN 1",
  Swedish "Byt PIN 1", Estonian "Muuda PIN 1") and its three siblings
  ("Change PIN 2" / "Vaihda PIN 2" / "Byt PIN 2" / "Muuda PIN 2",
  "Reset PIN 1" / "Palauta PIN 1" / "Återställ PIN 1" / "Lähtesta PIN 1",
  "Reset PIN 2" / "Palauta PIN 2" / "Återställ PIN 2" / "Lähtesta PIN 2"),
  because the iPhone lays the four tabs out two by two and the full names
  truncate there. Any change to a tab label is verified by rendering it
  on a real iPhone in all languages.
  The activation form, titled "Identity card activation" ("Organisation
  card activation" for an organization card), has three
  groups, headed "Activation PIN", "Basic PIN 1" and "Signature PIN 2"
  (Finnish "Perustunnusluku 1", Estonian "Põhi-PIN 1"), so a filled field still says what
  it holds. "Basic PIN 1" (Finnish "Perustunnusluku 1", Swedish "Grund PIN 1", Estonian "Põhi-PIN 1")
  and "Signature PIN 2" ("Allekirjoitustunnusluku 2", "Signaturkod 2", "Allkirja-PIN 2") are
  also the credential names the PIN prompts take and the token label
  Safari and the system show, without parentheses, as `refineid/core`'s
  PKCS#11 module writes them.
- **Activation PIN.** The credential in DVV's activation letter takes
  DVV's official name from the letters: "Activation PIN", Finnish
  *aktivointitunnusluku*, Swedish *aktiveringskod* (definite
  *aktiveringskoden*). The one name covers both activation schemes,
  the one where the letter's code is the PUK and the one where both
  PINs ship preset to it; "activation code" is not used.
- **Both PINs blocked.** When PIN 1 and PIN 2 are both blocked and the
  PUK is not at one try left, card management offers one form in place
  of "Reset Basic PIN 1" and "Reset Signature PIN 2": groups headed
  "PUK", "Basic PIN 1" and "Signature PIN 2", laid out as the
  activation form, and a "Reset" button. It resets PIN 1, then PIN 2 only if PIN 1 was reset, with the
  one PUK entry, on any card that does not await activation.
- **At no tries left the command goes to the card.** One rule holds for
  PIN 1, PIN 2, the PUK and the activation PIN: a command that could
  spend a try is refused at one try left (the last attempt) and at an
  unreadable counter (including counts above the card profile's retry
  limit), and a PUK reported verified reads as unreadable. A reading of
  none left or blocked goes through: the card answers for itself and
  spends nothing, and the software cannot know which code the holder has
  in hand, so it must not close a recovery the card would allow. The
  card's answer reaches the holder as blocked, with the PUK as the way
  back (gated solely by the PUK's own counter, regardless of PIN1/PIN2
  tries). The counter row may read a credential as blocked before any
  prompt, as information, since that reading sends no credential; no
  button is disabled by it. A button that is off while every entry is valid
  says why beside it, in the words the refusal itself uses.
- **Development tools stay out of the way.** On iPhone and iPad, the
  ladybug in the top toolbar opens the diagnostics report with its build
  number, card timing and live errors. Errors accumulate quietly until the
  developer opens the list. The bottom safe area belongs to the app's
  actions. The Mac uses its Errors window. TestFlight and Release builds
  omit these tools.
