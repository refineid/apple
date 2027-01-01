# Before a UX redesign

Read [ui.md](ui.md) first. Those rules stay. A redesign changes how a
rule is drawn only when the new drawing keeps the rule.

The sources below are the checks. A source informs a check. It does not
override a card specification, an observed failure, or ui.md. Citing one
is not an argument from authority ([references.md](../references.md)).

## Platform

Apple's [Human Interface Guidelines](../references.md#apple_hig) cover
platform behaviour: standard controls, keyboard access, VoiceOver, and
the placements people already know. They describe intent. Where the
running system disagrees, the observation wins.

[Adopting Liquid Glass](../references.md#apple_liquid_glass) says
standard SwiftUI, UIKit, and AppKit components take the material when
the app is built with the current SDK. Use custom glass sparingly, on
the most important functional elements. A custom background on a control
can fight the system material. Test Reduce Transparency and Reduce
Motion. The page does not decide which RefineID surface is a control,
and it does not ask for a new layout.

## The next step

[Krug](../references.md#krug2000dontmakemethink): a person should see
what to do without studying the screen. The book is about the web. It
does not import web patterns into this window.

[Norman](../references.md#norman1988design): the state of the card has
to be legible before an irreversible act. A spent PIN retry and a
signature with the wrong key cannot be undone. Norman does not choose
the cue.

[Raskin](../references.md#raskin2000humane): attention is scarce, and a
mode is a state the person must remember. One status line that replaces
itself keeps the current task visible. Raskin does not set the wording.

[Tesler](../references.md#tesler2012modeless): modes raise the error
rate. Cut, copy, and paste work because the selection and the command
stay separate. A redesign that adds a mode the holder must remember
needs a reason the card requires. The history does not choose that
reason.

[About Face](../references.md#cooper2014aboutface): design from the
holder's goal. Here the goal is already named by the card, the
document, or the request. A persona does not add a screen, and it does
not override the card state.

## The review

[Nielsen's heuristics](../references.md#nielsen1994heuristics) are a
checklist. For this window the useful ones are visibility of status,
the holder's words, control and freedom, consistency with the platform,
error prevention, recognition rather than recall, minimal content, and
a plain error with a way back. Heuristic 10 allows help when the task
cannot be made clear. ui.md prefers changing the control. The
heuristics do not rank one rule above another.

[Shneiderman's golden rules](../references.md#shneiderman2016goldenrules)
ask for consistency, feedback, closure, error prevention, reversal,
control, and a low memory load. Rule 5 offers greying as a way to
prevent an error. ui.md omits an action the person cannot start,
because a greyed key makes them wonder how to enable it. The rules ask
for validation in the domain. They do not settle that choice.

[Direct manipulation](../references.md#shneiderman1983direct): the
holder acts on the visible object. Drop the documents, type the code,
sign the listed file. The paper does not specify the control.

[Universal design](../references.md#connell1997universal): the same task
has to work with VoiceOver, a keyboard, large text, and without colour
as the only signal. The principles do not set the layout. What the
running system speaks and focuses is the observation that counts.

## What may be drawn

[Rams](../references.md#rams_good_design): useful, understandable,
unobtrusive, honest, thorough, and as little design as possible. A new
material is justified when it makes the existing control clearer. The
principles do not pick a corner radius.

[Tufte](../references.md#tufte2001visual): a mark should carry
information. The book is about quantitative display. It does not
specify an identity line. It does argue against decoration that
competes with the identity, the file, and the result.

[Rand](../references.md#rand1993design): form carries meaning, and
fashion is a poor reason to redraw. The book does not specify this
app's marks.

[Grid systems](../references.md#mullerbrockmann1981grid): alignment and
spacing show which elements belong together. Two controls with
different jobs keep a visible gap. The handbook does not set the gap.

[Bainbridge](../references.md#bainbridge1983ironies): a fallback that
changes the result without saying so leaves the holder confident and
wrong. A redesign keeps a weaker signature, a different key, or a PIN
prompt from another source visible. The paper does not say that
refusing is always kinder than a visible fallback.

## After the drawing

Use the review in [ui.md](ui.md#review-a-change). Give someone the task
without the steps. Watch the first tap.
