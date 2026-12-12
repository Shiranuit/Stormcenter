---
name: stormcenter
description: Works in a Stormcenter brainstorming project through its MCP server (the stormcenter tools - project_overview, create_artifact, set_fields, place_on_board, read_kanban...). It covers organising the project tree and a glossary, writing ideas and questions, tracking work with Kanbans (milestones, priorities, a tracker per section), and laying out whiteboards: a map with frames and subframes, topic boards, trees, diagrams with shapes and arrows, and pictures. Use it whenever the user asks to brainstorm, organise, plan, prioritise, review or visualise anything in their Stormcenter project.
---

# Working in Stormcenter

A Stormcenter project is a graph of documents (ideas, questions, notes) with types, statuses and fields. Documents are joined by typed relations, filed in a tree of folders, laid out on whiteboards and ordered on Kanbans. Every change shows live in the user's app.

The MCP `guide` tool explains each tool. This skill says how to use them well, and its reference files hold worked examples. Read the one that fits the task before starting it:

| Task | Read |
|---|---|
| What Stormcenter can do, by goal, with the tool for each: search syntax, type workflows, tags, Kanban views (filter, group, swimlanes, sort), whiteboard options. Read it before saying something can't be done, or before doing by hand what a setting does | [references/features.md](references/features.md) |
| Setting up or reorganising folders, the overview, where boards, Kanbans and sources live | [references/project-tree.md](references/project-tree.md) |
| Templates for recurring document shapes, and the moves allowed between statuses (a type's workflow) | [references/project-tree.md](references/project-tree.md), section "Templates and workflows" |
| An imported project: states kept in tags (`decided`, `leaning`), relation types to retire, `find_problems` reporting "status in a tag" | [references/project-tree.md](references/project-tree.md), section "Statuses held in tags" |
| Naming things, keeping the project's vocabulary | [references/glossary.md](references/glossary.md) |
| Writing ideas, questions, answers and relations | [references/writing.md](references/writing.md) |
| Milestones, priorities, trackers, reviews | [references/planning.md](references/planning.md) |
| Whiteboards: the map, frames and subframes, topic boards, trees | [references/boards.md](references/boards.md) |
| Diagrams, shapes, arrows, pictures | [references/diagrams.md](references/diagrams.md) |

## Start every session the same way

1. `project_overview` and `get_tree`: the sections, boards, Kanbans, and how many questions and ideas sit in each status. For a quick digest of a section or a status, `search` with filters only and `preview: true` (`status:decided in:<section>`) gives each document's first line; `read_artifact` with `ids` and `body_only` reads several without their headers.
2. `list_fields`, `list_tags`, `list_templates`, and the Glossary document if there is one: the project's vocabulary. Reuse it, and never coin a second name for something that already has one. A type with recurring sections but no template, or a type whose statuses allow any move, is worth proposing to set up (project-tree.md, "Templates and workflows").
3. Before adding to a topic, `search` it with several wordings, then read the closest documents with `list_relations`. An idea already there is extended or linked, never written twice. Search syntax: `"phrase"`, `title:x`, `in:<section>`, `priority:none` (or `any`), `status:open,leaning` for any of several values, `created:>=2026-06-01` to compare, `-status:dropped` to exclude, `OR` between terms and parentheses to group (`(type:idea #combat) OR (type:question status:open)`); `grep` finds exact lines.
4. Before touching a board or a Kanban, `read_board` and `view_board`, or `read_kanban`.
5. Run `find_problems` on a project you don't know. Fix the mechanical findings (a broken link whose target is clear, a stale connector, a missing card) and list them in the report. Report the ones that need judgement (documents alone, same titles, missing types) to the user, or fix them only when the task asks for it. "Status in a tag" means the project keeps states in tags: convert them as project-tree.md shows, removing the tags.

## The target shape

```
<Project root>/
  Glossary            document: the project's own words
  <Project> map       whiteboard: one frame per section, subframes by subtopic
  Roadmap             Kanban: a column per milestone
  Priorities          Kanban: Now / Next / Later
  Sources/            raw material the ideas came from (type source): linked, never on a board
  <Section>/          one folder per section, a topic noun ("Billing", "Combat", "Characters")
    <Section>: tracker   Kanban scoped to the folder, columns by status
    <topic board>        whiteboard, only when a topic needs room: a diagram, a comparison, a tree
    ideas and questions, each its own document
```

Whiteboards follow **thinking**, not folders. The map shows everything at once, so relations between sections stay visible. A topic board is made when one topic needs its own space, and it sits as a nested card in its subframe on the map. A whiteboard per section only repeats the folders and hides the links between sections.

When a project differs from this shape, propose the change, say what moves, and wait for a yes before moving many things.

## The working loop

1. **Understand:** search, read, and list the open questions on the topic.
2. **Diverge:** write a few genuinely different ideas, one document each, each with a concrete example, linked to where they come from. Mark rivals `alternative-to` each other.
3. **Ask:** every open point becomes a question: `create_artifact` with `about` the document it concerns. A choice between rivals is one question that compares them.
4. **Triage:** set a priority on what matters now, a milestone on what is planned, and order the tracker.
5. **Lay out:** put the cards in their subframe on the map (or on the topic board), each question beside its document, then run `draw_relations` and check with `view_board`.
6. **Converge with the user:** write the answer under `## Answer`, link what it shaped (`shapes`), and move the question to `answered` with `set_fields`. Only the user decides: set `decided` when they say so.
7. **Report:** what was added and changed, as `[[id|Title]]` links; what is now in "now"; and the questions waiting for the user.

## Best practices

- **One idea per document**, titled with the idea itself: "Guests see only the boards shared with them", not "Sharing ideas".
- **Questions are documents, never bullets.** Each is decision-shaped, ends with "?", and is asked about its origin.
- **Prefer precise relations:** expands, depends-on, alternative-to, contradicts, example-of. Use `related` last.
- **Tags are themes, fields are values.** A priority, milestone or area is a field, never a tag. Every tag has a description (`describe_tag`) saying what belongs under it.
- **Let the schema carry the shape.** Documents of one kind share a template, so `create_artifact` starts them with their sections. Statuses move by their type's transitions with `set_fields`; the reply lists the moves open next. A status further along the chain is reached in one call (from proposal straight to decided when proposal → favoured → decided is defined), as long as each move's requirement is met; the error names the one that isn't.
- **Raw sources stay in their folder.** Once their ideas are drawn out, they aren't worked on: keep them off the whiteboards and out of other documents, and cite them by link.
- **Folders are topics.** Never use folders for status ("Done", "To sort"), and avoid "Misc". Status lives in statuses, and order lives on Kanbans.
- **Keep "now" short.** Give "now" to three to five items per section, and clear it when they are done.
- **Edit in place:** use `edit_body` with exact passages, or with line ranges from `read_artifact` `line_numbers` (pass `if_updated`). Use `outline` and `section` for long documents, and `grep` with `context` to find a passage. Rewrite a whole body (`update_artifact`) only for a new document. An edit that would drop an anchor something links to is refused: keep the ` ^name` at the end of the block, and use `drop_anchors` only when the link should break.
- **Use batches:** `link` with `links`, `set_fields` with `ids`, `read_artifact` with `ids`, `tag_artifacts` with `ids`, `update_relation` with `relations`.
- **Lay out with the tools, not coordinates:** `frame` plus `arrange_on_board`, `arrange_as_tree` and `tidy_board`. After every layout change, run `find_problems` for the faults and look at `view_board` (the whole map, then the frame you changed).
- **Quality over volume.** A few sharp, linked ideas and well-asked questions beat a page of generic ones.
- **Every change goes through the stormcenter tools.** Never edit the project's files on disk.
- **Ask before wide changes:** moving many documents, deleting, renaming tags, replacing Kanban columns. When the user has already said to go ahead, make them and list them in the report. A rejected idea is set to `dropped` rather than deleted. A deleted document goes to the project's trash: `list_trash` shows what is there and `restore_from_trash` brings one back with its relations and its cards on boards and Kanbans. Emptying the trash is the user's, in the app.
- **Reorganise, don't rewrite.** The user's ideas keep their words. Context you add to a document is appended and says it was added; folder descriptions are yours to update.
