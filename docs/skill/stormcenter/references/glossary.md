# The glossary

A brainstorm coins words: the Wound, the Hollow Below, the corruption front, a seal. Once a word is coined, everyone, the agent included, must use it for the same thing, or search and links stop connecting ideas. The Glossary document holds these words.

## Where and what

- One document named **Glossary** at the project root, tagged like the Overview, and linked from the Overview.
- It holds the words the project gives a meaning of its own: names of places, forces, peoples, systems and mechanics, and the project's jargon. Ordinary words don't belong in it, and neither do the types and statuses, which `list_fields` already describes.
- It has one `##` section per term, in alphabetical order. The first line is the definition in one sentence. Then comes where the term is designed (a link), and optionally what it is not and its old names. The section ends with a readable anchor, so other documents can link to the term itself.

## Example body

```
Words this project gives a meaning of its own. One section per term, alphabetical.

## Corruption front
The edge of corrupted land: it spreads from the Wound like combustion, one realm step a year, and sanctity holds it back.
Designed in [[z3k0jm4b|Corruption: an arrival-time field]]. ^corruption-front

## Hollow Below
The bottom of the underground's deep stack of layers.
Designed in [[53qydqf7|The underground: a deep stack down to the Hollow Below]]. ^hollow-below

## Seal
A property of the world that holds a great evil bound (a grove's sanctity, a glacier's cold); break the property and the seal breaks.
Designed in [[fjevh55q|Seals the world can break by property]]. ^seal
```

Other documents then link the term where it first appears: `[[<glossary id>#^seal|seal]]`.

## Keeping it alive

- **Check before naming.** Read the Glossary, then `search` the name before using a new one. Reuse the existing word even when you would have chosen another.
- **Add the term when you coin it.** A new term goes in the same pass as the document that coins it, with `edit_body` inserting the section in alphabetical order.
- **Ask about synonyms.** When two words name one thing (ward and seal, enemy and monster), ask a question about which to keep, then record the loser under "Also called".
- **Graduate a term that grows.** When a definition grows past a short paragraph, the term has become an idea: `promote` its section into its own document. The embed it leaves keeps the Glossary complete, and the term's links still lead somewhere.
- **Keep tags in step.** Tags are the same vocabulary seen from the other side. When a term is renamed, rename its tag too (`rename_tag`).
