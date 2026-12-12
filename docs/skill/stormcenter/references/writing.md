# Writing ideas, questions and answers

The examples below show the form. Their content is illustrative: take real content from the project.

## Titles

| Good: the thing itself | Bad: a container or a vague word |
|---|---|
| Guests see only the boards shared with them | Sharing ideas |
| Enemies grow tougher the farther you go from home | Difficulty |
| Does the narrator learn the truth before the midpoint? | Twist? |
| Which pricing model do we launch with? | Thoughts on pricing |

A card shows the title and the first lines. So the first sentence states the idea, and where it came from goes last.

## An idea

Create it with `create_artifact`: type `idea`, parent the section folder, plus fields and tags. The type's template supplies the sections if the project has one (`list_templates`). Write the body in this order:

```
A team can invite guests who see only the boards shared with them, and never take a seat.

**Why:** agencies work with clients who must not see the rest of the workspace ([[<id>|Who shares a workspace]]).

**How it works:** an owner shares a board with an email address; the guest opens it from the link, can **comment**, and sees nothing else in the workspace.

**Costs:**
- every board needs per-person access checks
- search must leave out what a guest can't see

**Sources:** [[<id>|Interviews: three agencies]].
```

### Formatting

A reader skims before reading, on a card and in the document, so the Markdown shows the structure:
- **Bold labels** for the parts of a short document (**Why:**, **How it works:**, **Costs:**), so each part can be found at a glance.
- **`##` headings** once a document has more than about four parts, or a part runs past a paragraph. The app lists headings in the document's outline, and `read_artifact` with `section` reads one.
- **Lists** for three or more parallel items (costs, options, examples) rather than a sentence of commas.
- **Bold** the one or two key terms of a paragraph, not whole sentences. A catalogue gets a `##` heading per group.

Then:
- `link` it to where it comes from (`expands` the source idea, `depends-on` what it needs), and mark rivals `alternative-to`.
- Every open point becomes a question (below). Never write a "TODO" or "?" bullet.
- Set its `priority` if it is being worked on now, and its milestone if it is planned for one.

## A question

```
create_artifact
  title: "Can a guest become a member without losing what was shared with them?"
  about: <idea id>                     the document it came from (about_anchor for one block)
  body: "Why it matters: ...  Options so far: A ..., B ...  What would settle it: ..."
```

`about` makes it a question (type question), linked to that document and filed beside it. If the project has a question template, write into its sections instead of the line above.

- Make it decision-shaped and specific. One question per document; split a question with parts, and link the parts `depends-on`.
- A choice between rival ideas is a single question about the source idea. Its body compares the rivals: what each is best at, what it costs, what it needs, with a link to each.
- A tentative answer goes under `## Leaning` in the question's document, with `set_fields` status `leaning`. It stays open.

## An answer

- Write it under `## Answer` in the question (`edit_body` with `append`), `link` the documents the answer changed or decided with type `shapes` (question to document), then `set_fields` status `answered`. The move is refused while the answer is missing.
- The answer states the answer itself in a sentence or two ("Per seat, billed monthly; guests are free."), then links where it is designed. "See [[<id>|Pricing]]" alone makes every reader take one more hop.
- The idea that was chosen becomes `decided` (only on the user's word) and gets a closing line "Shaped by: [[question id|the question]]". Its rivals become `dropped`, each with a line saying why, or `parked` when they may come back.
- When the answer says it all, no decision document is written: the answered question is the record.

## Relations

| From → to | Use when |
|---|---|
| expands | A develops B in more detail: a mechanic of a system, a part of a place |
| depends-on | A only works if B exists |
| alternative-to | A and B answer the same need; pick one |
| contradicts | A and B can't both hold. Ask a question about it |
| example-of | A is a concrete case of the general idea B |
| highlights | A points at something in B, often a block |
| related | nothing more precise is true |

`questions` and `shapes` are made by `create_artifact` with `about` and when answering, never otherwise. Add a note to a relation when its reason isn't obvious.

## Tags, fields, types

- **Tag:** a theme across sections, such as combat, lore or ui. Keep it to a few per document, the most telling first, because a card takes the first tag's colour. Give each tag a description with `describe_tag`: one sentence on what belongs under it ("Fights, damage and the moves the player makes in them"). The app shows it when the tag is hovered, and `list_tags` returns it, so the next tagging uses the tag the same way. When you create a tag, describe it; when `list_tags` shows tags without one, describe them from what they hold. `set_tag_color` sets its colour.
- **Field:** anything with a fixed set of values: priority, milestone, area, owner.
- **Type:** what the document is: an idea, a question, or one the project defines (catalogue, source, task). A list of candidates is a catalogue, not an idea.
