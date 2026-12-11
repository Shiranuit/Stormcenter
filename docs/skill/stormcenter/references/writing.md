# Writing ideas, questions and answers

The examples below show the form. Their content is illustrative: take real content from the project.

## Titles

| Good: the thing itself | Bad: a container or a vague word |
|---|---|
| Generated warlords | Villain ideas |
| Danger grows with distance from the start village | Difficulty |
| Does an age end with a timeskip? | Timeskip? |
| Which model drives the long story? | Thoughts on story |

A card shows the title and the first lines. So the first sentence states the idea, and where it came from goes last.

## An idea

Create it with `create_artifact`: type `idea`, parent the section folder, plus fields and tags. The type's template supplies the sections if the project has one (`list_templates`). Write the body in this order:

```
Any leader with high intelligence and ambition founds a faction that recruits, builds and expands.

Why: the long story needs actors that arise from the world, not scripted villains ([[h6453zdx|The long story: balance and actors]]).

How it plays: a goblin chief with a run of victories gains a title, recruits two tribes and pushes against the nearest seal; when she falls, her lieutenants split the faction and fight over the gap.

Costs: factions need a recruitment and territory model, and a way for players to read their intent from afar.

Sources: [[x1tffs3d|N: Story that builds itself]].
```

Then:
- `link` it to where it comes from (`expands` the source idea, `depends-on` what it needs), and mark rivals `alternative-to`.
- Every open point becomes a question (below). Never write a "TODO" or "?" bullet.
- Set its `priority` if it is being worked on now, and its milestone if it is planned for one.

## A question

```
ask_question
  question: "Can a player's settlement grow into a faction, on the demons' side too?"
  about: 2x7ptjd6                      the document it came from (about_anchor for one block)
  details: "Why it matters: ...  Options so far: A ..., B ...  What would settle it: ..."
```

- Make it decision-shaped and specific. One question per document; split a question with parts, and link the parts `depends-on`.
- A choice between rival ideas is a single question about the source idea. Its details compare the rivals: what each is best at, what it costs, what it needs, with a link to each.
- A tentative answer goes under `## Leaning` in the question's document, with `set_fields` status `leaning`. It stays open.

## An answer

- `answer_question` with `answer` writes it under `## Answer` in the question and marks it answered. Use `shapes` to link the documents the answer changed or decided.
- The answer states the answer itself in a sentence or two ("Respawn at the last village; carried loot drops where you died."), then links where it is designed. "See [[Death]]" alone makes every reader take one more hop.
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

`questions` and `shapes` are made by `ask_question` and `answer_question`, never by hand. Add a note to a relation when its reason isn't obvious.

## Tags, fields, types

- **Tag:** a theme across sections, such as combat, lore or ui. Keep it to a few per document, the most telling first, because a card takes the first tag's colour.
- **Field:** anything with a fixed set of values: priority, milestone, area, owner.
- **Type:** what the document is: an idea, a question, or one the project defines (catalogue, source, task). A list of candidates is a catalogue, not an idea.
