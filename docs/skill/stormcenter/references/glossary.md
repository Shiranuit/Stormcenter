# The glossary

A brainstorm coins words: a product's "workspace" and "seat", a game's "stagger", the places and factions of a novel. Once a word is coined, everyone, the agent included, must use it for the same thing, or search and links stop connecting ideas. The Glossary document holds these words.

## Where and what

- One document named **Glossary** at the project root.
- It holds the words the project gives a meaning of its own: names of places, forces, peoples, systems and mechanics, and the project's jargon. Ordinary words don't belong in it, and neither do the types and statuses, which `list_templates` already describes.
- It has one `##` section per term, in alphabetical order. The first line is the definition in one sentence. Then comes where the term is designed (a link), and optionally what it is not and its old names. The section ends with a readable anchor, so other documents can link to the term itself.

## Example body

```
Words this project gives a meaning of its own. One section per term, alphabetical.

## Guest
Someone outside the team who sees only the boards shared with them, and never takes a seat.
Designed in [[<id>|Guests see only the boards shared with them]]. Not a "viewer", who is a member with read-only rights. ^guest

## Seat
One paid place in a workspace; each member takes one.
Designed in [[<id>|Pricing per seat, billed monthly]]. Also called: licence (old name). ^seat

## Workspace
Everything one team shares: its members, boards and billing.
Designed in [[<id>|One workspace per team]]. ^workspace
```

Other documents then link the term where it first appears: `[[<glossary id>#^seat|seat]]`.

## Keeping it alive

- **Check before naming.** Read the Glossary, then `search` the name before using a new one. Reuse the existing word even when you would have chosen another.
- **Add the term when you coin it.** A new term goes in the same pass as the document that coins it, with `edit_body` inserting the section in alphabetical order.
- **Ask about synonyms.** When two words name one thing (client and customer, enemy and monster), ask a question about which to keep, then record the loser under "Also called".
- **Graduate a term that grows.** When a definition grows past a short paragraph, the term has become an idea: `promote` its section into its own document. The embed it leaves keeps the Glossary complete, and the term's links still lead somewhere.
- **Keep tags in step.** Tags are the same vocabulary seen from the other side. When a term is renamed, rename its tag too (`rename_tag`). A tag that names a glossary term takes the term's definition, shortened to a sentence, as its description (`describe_tag`).
