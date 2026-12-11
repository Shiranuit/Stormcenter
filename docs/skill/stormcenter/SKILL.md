---
name: stormcenter
description: Works in a Stormcenter brainstorming project through its MCP server (the stormcenter tools - project_overview, ask_question, place_on_board, read_kanban...). It covers brainstorming ideas and questions, organising sections, and tracking the work with Kanbans: priorities, milestones, one project roadmap and one tracker per section. It also covers drawing diagrams on whiteboards with frames and subframes, shapes, lines, arrows and pictures. Use it whenever the user asks to brainstorm, plan, organise, prioritise, review or visualise anything in their Stormcenter project.
---

# Working in Stormcenter

Stormcenter holds a project as a graph of documents with types, statuses and fields. It has typed relations between documents, whiteboards (they nest) and Kanbans, and every change shows live in the user's app. The MCP server's `guide` tool is the manual; this skill is the way of working that uses all of it.

## 1. Before changing anything

1. Read the guide topics for the job. Always read `brainstorming`. For tracking, read `planning` and `kanbans`. For boards, read `whiteboards` and `diagrams`. `guide` with no topic lists them all.
2. Run `project_overview` and `get_tree`: they show the sections (folders), the existing whiteboards and Kanbans, and how many questions and ideas sit in each status.
3. Run `list_fields`, `list_tags` and `list_templates`. Reuse what exists: a field the project already has for milestones (a phase, a release, a build plan step) is the milestone field, and a template for a type is what its documents start from.
4. Read the boards and Kanbans you will touch (`read_board` and `view_board`, `read_kanban`), and search the topic before adding to it. An idea already there is linked or extended, never written twice.

## 2. The shape of a well-kept project

| Where | What |
|---|---|
| Top of the project | An overview document, a **Roadmap** Kanban (columns per milestone), a **Priorities** Kanban (Now / Next / Later) and the main whiteboard, which nests the section boards |
| Each section folder (Story and magic, Biomes...) | Its documents, a **section whiteboard** (one frame per subtopic, subframes inside) and a **section tracker** Kanban |
| Every document | A type and status, a priority when it is being worked on, a milestone when it is planned for one, and relations to what it comes from |
| Every open point | A question document made with `ask_question`, about the document it came from |

The user may already have part of this. Build what is missing, matching the names and styles already used, and say what you added.

## 3. Setting up tracking

Do this once per project, after showing the user the plan: it adds fields and boards they will live with.

1. **Priority field**, if none exists:
   `define_field` with key `priority`, kind `choice`, options `now`, `next` and `later` (each with a description), types `idea`, `question` (plus `task` if used) and `on_cards: true`.
2. **Milestone field**, unless one exists:
   `define_field` with key `milestone`, kind `choice` and one option per milestone in order (`m1-prototype`, `m2-vertical-slice`...), each described by what it delivers, with `on_cards: true`. Ask the user what the milestones are if nothing in the project says so.
3. **Task type**, only if the project needs work items that are neither ideas nor questions ("Draw the region map", "Write the culture catalogue"):
   `define_type` with key `task` and statuses `todo`, `doing`, `done` and `dropped`, each described.
4. **A tracker in each section**:
   - `create_artifact` with kind `kanban`, parent the section folder, template `empty`, and the title "<Section>: tracker".
   - `set_kanban_scope` with folder set to the section.
   - `set_kanban_columns` with:
     `["Open questions #status:open", "Leaning #status:leaning", "Proposals #status:proposal", "Favoured #status:favoured", "Decided #status:decided"]`
     With tasks, add `"To do #status:todo", "Doing #status:doing", "Done #status:done"`.
5. **Project Kanbans** at the top, each scoped to the root folder:
   - **Roadmap**: one column per milestone, tied to it (`"M1 Prototype #milestone:m1-prototype"`, ...).
   - **Priorities**: `["Now #priority:now", "Next #priority:next", "Later #priority:later"]`.
6. Put each section tracker on its section whiteboard as a card (`place_on_board` with its id), and the Roadmap on the main board: the user can open and use them in place.

Tied columns fill themselves: answering a question or deciding an idea moves its card. Order within a column means priority, so use `place_on_kanban` with `position: 0` for the most pressing. The same document shows on its section tracker, on the Roadmap and on Priorities at once, with no copies needed.

## 4. The working loop

For each topic the user brings:

1. **Understand.** Search with several wordings, then read the closest documents, their relations and their open questions.
2. **Diverge.** Write a few genuinely different ideas, one per document, each with a concrete example. Create them with `create_artifact` and type `idea` in the section's folder. Link each one to its source (`link`: expands, alternative-to, depends-on, example-of). Mark rivals `alternative-to` each other.
3. **Ask.** Every open point becomes `ask_question` with `about` set to the document it concerns, and with `details` covering why it matters, the options and what would settle it. A choice between rival ideas is one question that compares them.
4. **Triage.** Use `set_fields` to give what matters a priority (`now` only for what blocks progress) and, when planned, a milestone. Order the "now" cards on the section tracker.
5. **Lay out.** Put the new cards on the section whiteboard in the frame of their subtopic, each question next to its document, and connect them with `draw_relations`. Then check with `view_board`.
6. **Converge only with the user.** Answer questions with `answer_question`, linking what the answer shaped with `shapes`. Set an idea to `decided` only when the user has decided it. A favourite of yours is `favoured`, or a leaning on the question.
7. **Report.** List what you added and changed with `[[id|Title]]` links, what is now in "now", and the questions waiting for the user.

## 5. Whiteboards: frames and subframes

- Use one whiteboard per section, and keep it to that section. The main board nests the section boards as cards. `update_board_nodes` with `show: [x, y, w, h]` picks what a nested card shows.
- A section board gets **one frame per subtopic** (Corruption, Sanctity, Seals), with **subframes** for its parts: Decided, Open questions and Proposals, or Mechanics, Lore and References. Build them from the inside out: `frame_on_board` around the cards of each part, then `frame_on_board` around those frames, titled with the subtopic.
- Let the tools place cards. Put cards in a frame with `frame` in `place_on_board` (no x and y), then run `arrange_on_board` on that frame, and `tidy_board` if anything overlaps. A document card's height is known only once placed, and frames grow as they are arranged, so run `read_board` again before placing anything beside them.
- Place the source idea first or on the left, the ideas that expand it to its right, rival alternatives side by side, and each question next to the card it is about.
- Use groups (`group` in `place_on_board` or `update_board_nodes`) for things that must move together, such as a picture and its caption, or a shape and its label. Frames are for clusters, and groups are for drawings.
- Copy a layout that works (a legend, a standard loop) to another board with `copy_on_board`.

## 6. Diagrams: shapes, lines, arrows

Draw whenever a structure is easier to see than to read: a game loop, a process, a decision tree, a state machine, a map of how systems feed each other, a timeline or a hierarchy.

- **Mermaid first.** `draw_mermaid` turns `graph TD` / `graph LR` source into shapes, labelled arrows and frames (one per subgraph), already laid out, either on a new board or on an existing one at x, y.
- **By hand**, with fixed meanings for shapes:
  - ellipse: a start, an end or an event
  - rect: a step or a thing
  - diamond (`shape: "diamond"`): a decision
  - hexagon (polygon with 6 sides): a system or a resource
  - triangle: a warning
- **Fit the shape to its words.** At the default font a character takes about 8 units and a line about 20. A 200x100 rect holds three lines of some 22 characters, and diamonds and ellipses need half as much again. Keep labels short.
- **Arrows** are `connect_on_board` with `line: true` and `heads: "end"`, with a label on every branch of a decision (yes / no). Ends can be free `[x, y]` points. Bend around cards with `update_board_edges` `points`.
- **Styles carry meaning:** `dash: "dashed"` for optional or uncertain, `"dotted"` for planned, a fill per kind of step and `"none"` for outlines. Add a small **legend** frame when colours or dashes mean something.
- **Put the design documents beside the drawing** in their own frame, with lines from each step to the card that designs it. When such a line really is a relation, `update_board_edges` with `relation_type` turns it into one.
- **Check `view_board` after drawing.** It shows text cut off in a shape, arrows crossing and nodes that joined the wrong frame. Fix them before reporting.

## 7. Pictures

Images make a board readable at a glance, so use them when one exists or can be made:
- mood and reference pictures beside the biome, culture or place they set
- sketches, maps and screenshots beside the mechanic they show
- a chart you render to PNG from data (a curve, a distribution) beside the balancing question it informs

To add one:
1. Bring it in with `import_file` (png, jpg, gif, webp or bmp; SVG is stored but not drawn).
2. Write in its body what it shows and why it is there, with `update_artifact`. That text is how it is found and reasoned about.
3. Place it on the board in the frame of what it illustrates, sized to its proportions, with a short text caption in the same group.
4. `read_artifact` returns an image as a picture, and `view_board` draws the pictures on the board, so look before describing.

## 8. Comments

- A remark about a document's text goes in a thread on that block (`comment` with `anchor`), not in the text. On a board, pin it to a node.
- When a thread's request is done, reply in it saying what changed, then `resolve_thread`. Use `delete_comment` only for something written by mistake.

## 9. Ground rules

- Every change goes through the stormcenter tools. Never edit the project's files on disk.
- Before restructuring widely (moving many documents, deleting, renaming tags, replacing Kanban columns), say what will change and get the user's go-ahead. `delete_artifact` sends to the trash, but setting an idea's status to `dropped` usually serves better.
- The user decides. Propose, compare and ask, and leave `decided` to them.
- Quality over volume. A few sharp, linked ideas and well-asked questions beat a page of generic ones.
