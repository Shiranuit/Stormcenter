# The project tree

Folders are storage by topic, and nothing else. Meaning lives in relations, state in statuses, order on Kanbans. A good tree lets the user guess where something is filed from its topic alone.

## Example: a game world brainstorm

```
World brainstorm/                         root: the scope of the project
  Overview                                document, tag overview
  Glossary                                document, tag overview
  World map                               whiteboard: one frame per section
  Roadmap                                 Kanban: Phase D | Phase E | ... (tied to the milestone field)
  Priorities                              Kanban: Now | Next | Later
  Questions                               Kanban: every question, by status (scope: type question)
  Sources/                                material ideas come from (type source); kept off the boards
    W: World structure
    S: Living systems
  World shape and regions/
    World shape and regions: tracker      Kanban scoped to this folder
    Regions of 4 to 16 km2                idea, decided
    Danger grows with distance from the start village
    How is danger laid out on the map?    question, answered
  Story and magic/
    Story and magic: tracker
    Corruption: how it spreads            whiteboard: a diagram, nested on the World map
    Corruption: an arrival-time field     idea, decided
    Sanctity: a field computed from its sources
    Which model drives the long story?    question, leaning
  Cultures/
    Cultures: tracker
    Human cultures/                       a subfolder, because Cultures holds more than 25 documents
    Non-human societies/
```

## Rules

- **Sections are folders one level under the root**, named with a topic noun: "Story and magic", "Biomes and landforms". Write in each folder's body what belongs in it (`update_artifact` with body), since that text helps decide where new documents go.
- **Use a subfolder only when a section passes about 25 documents** and splits cleanly in two or three ("Human cultures", "Non-human societies"). Keep the tree three levels deep at most. A deep tree hides things; search and boards find them better.
- **These are never folder names:** a status ("Done", "Decided", "Ideas", "To sort"), a priority, a person, a date, or "Misc". Each of those is a status, a field, a tag or a Kanban column.
- **Questions live beside what they are about.** `ask_question` with `about` files them there, so there is no "Questions" folder. The Questions Kanban gathers them all.
- **Boards and Kanbans live in the folder of their scope:** the map and the project Kanbans at the root, a section tracker and its topic boards in the section.
- **Raw sources stay raw, in a "Sources" folder**, with their own type: viewpoint reports, research, transcripts, notes the user pasted. Once their ideas have been drawn out into documents, the work goes on in those documents and on the boards, and the sources aren't updated again: they are the record of where the ideas came from. So they stay off every whiteboard (no Sources board, no Sources frame on the map) and out of other documents' bodies (no embeds). Documents cite them in a closing "Sources:" line, as links. Put a source on a board or in a document only when the user asks for it.
- **Keep sources; don't call one processed until it is.** A source usually holds a long tail of ideas that never became documents. In a trial on this kind of project, about half of the reports' named ideas existed only in the reports. So never delete a source, and before treating one as done, check its named ideas against the project (`search` or `grep` each). Write a document for each idea worth keeping, and list the rest in the source's own body under "Not taken up", so the gap is visible.
- **The Overview is the front door, and it opens on the content.** A newcomer reads it first, so it starts with what the thing is ("the world in brief": a paragraph a new team member could act on), then "Decided so far", one line per decided idea linking it, and the open questions that matter most. Only then comes how the project is organised: the types, statuses and fields in a line each, and links to the map, the Kanbans and the Glossary. How the project was made goes last, in a line or two. Update it when decisions or structure change.

## Reorganising an existing project

1. Read the tree and count documents per folder.
2. Propose the moves in one list ("Move X, Y, Z from Misc to Cultures"; "Split Cultures into ..."), and wait for the user's yes.
3. Move with `move_artifact`: relations, comments and board placements follow the document.
4. When a document mixes several ideas, `promote` each section into its own document instead of copying text. It leaves an embed behind, and comments on the moved blocks follow.
5. Update the Overview, the section trackers' scope and the map's frames to match.

## Statuses held in tags

Imported projects often keep state in tags (`decided`, `leaning`, `question`). Move it into types and statuses, one tag at a time:

1. `list_tags`, then decide with the user which tags are states and which status each one becomes (`leaning` becomes `favoured`, say). A theme tag ("converged") stays a tag.
2. `define_type` for any type the project lacks, with the statuses it needs.
3. For each state tag: `search` with `tag:decided` (`limit: 0` lists every hit), `set_fields` with `ids`, type and status, then `tag_artifacts` with those `ids` and `remove: [decided]`. The reply to `set_fields` names any document whose status could not change.
4. Put each card's topic tag first with `tag_artifacts` and `first: true`, so it takes its section's colour.
5. Run `search` with `type:none kind:document` and `find_problems` to catch what was missed, then update the Overview's line on types and statuses.
6. A relation type that changes meaning moves the same way: `list_relations` with `type` lists them all, and `update_relation` with `relations` retypes them (`reverse: true` turns them round).
