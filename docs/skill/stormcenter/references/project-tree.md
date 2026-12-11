# The project tree

Folders are storage by topic, and nothing else. Meaning lives in relations, state in statuses, order on Kanbans. A good tree lets the user guess where something is filed from its topic alone.

## The shape

```
<Project>/                                root: the scope of the project
  Overview                                document: the front door
  Glossary                                document: the project's own words
  <Project> map                           whiteboard: one frame per section
  Roadmap                                 Kanban: a column per milestone (tied to the milestone field)
  Priorities                              Kanban: Now | Next | Later
  Questions                               Kanban: every question, by status (scope: type question)
  Sources/                                raw material the ideas came from (type source)
  <Section>/                              one folder per area of the subject
    <Section>: tracker                    Kanban scoped to this folder
    <topic board>                         whiteboard, only when a topic needs room; nested on the map
    <idea>                                idea, with its status
    <question?>                           question, beside what it asks about
    <Subsection>/                         only when the section outgrows one folder
```

Sections are the areas of the subject, so they depend on the project:

| Project | Sections might be |
|---|---|
| A game | Combat, Economy, World and places, Story, Progression |
| A product | Onboarding, Billing, Integrations, Mobile app |
| Research | Background, Methods, Experiments, Findings |
| A novel | Characters, Plot, Setting, Themes |

## Rules

- **Sections are folders one level under the root**, each named with a topic noun. Write in each folder's body what belongs in it (`update_artifact` with body), since that text helps decide where new documents go.
- **Use a subfolder only when a section passes about 25 documents** and splits cleanly in two or three. Keep the tree three levels deep at most. A deep tree hides things; search and boards find them better.
- **These are never folder names:** a status ("Done", "Decided", "Ideas", "To sort"), a priority, a person, a date, or "Misc". Each of those is a status, a field, a tag or a Kanban column.
- **Questions live beside what they are about.** `ask_question` with `about` files them there, so there is no "Questions" folder. The Questions Kanban gathers them all.
- **Boards and Kanbans live in the folder of their scope:** the map and the project Kanbans at the root, a section tracker and its topic boards in the section.
- **Raw sources stay raw, in a "Sources" folder**, with their own type: interviews, research notes, meeting transcripts, reports, notes the user pasted. Once their ideas have been drawn out into documents, the work goes on in those documents and on the boards, and the sources aren't updated again: they are the record of where the ideas came from. So they stay off every whiteboard (no Sources board, no Sources frame on the map) and out of other documents' bodies (no embeds). Documents cite them in a closing "Sources:" line, as links. Put a source on a board or in a document only when the user asks for it.
- **Keep sources; don't call one processed until it is.** A source often holds more ideas than ever became documents, and once it is gone nobody can tell what was left behind. So never delete a source, and before treating one as done, check its named ideas against the project (`search` or `grep` each). Write a document for each idea worth keeping, and list the rest in the source's own body under "Not taken up", so the gap is visible.
- **The Overview is the front door, and it opens on the content.** A newcomer reads it first, so it starts with what the project is about (a paragraph someone new could act on), then what is decided so far, one line per decision linking its document, and the open questions that matter most. Only then comes how the project is organised: the types, statuses and fields in a line each, and links to the map, the Kanbans and the Glossary. How the project was made goes last, in a line or two. Update it when decisions or structure change.

## Reorganising an existing project

1. Read the tree and count documents per folder.
2. Propose the moves in one list ("Move X, Y, Z from Misc to <Section>"; "Split <Section> into ..."), and wait for the user's yes.
3. Move with `move_artifact`: relations, comments and board placements follow the document.
4. When a document mixes several ideas, `promote` each section into its own document instead of copying text. It leaves an embed behind, and comments on the moved blocks follow.
5. Update the Overview, the section trackers' scope and the map's frames to match.

## Statuses held in tags

Imported projects often keep state in tags (`decided`, `leaning`, `todo`). Move it into types and statuses, one tag at a time:

1. `list_tags`, then decide with the user which tags are states and which status each one becomes (`leaning` becomes `favoured`, say). A theme tag stays a tag.
2. `define_type` for any type the project lacks, with the statuses it needs.
3. For each state tag: `search` with `tag:<tag>` (`limit: 0` lists every hit), `set_fields` with `ids`, type and status, then `tag_artifacts` with those `ids` and `remove: [<tag>]`. The reply to `set_fields` names any document whose status could not change.
4. Put each card's topic tag first with `tag_artifacts` and `first: true`, so it takes its section's colour.
5. Run `search` with `type:none kind:document` and `find_problems` to catch what was missed, then update the Overview's line on types and statuses.
6. A relation type that changes meaning moves the same way: `list_relations` with `type` lists them all, and `update_relation` with `relations` retypes them (`reverse: true` turns them round).
