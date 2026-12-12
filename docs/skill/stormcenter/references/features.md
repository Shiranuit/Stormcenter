# Everything Stormcenter can do

A catalogue of what the project can hold and show, by goal, with the tool and arguments that do it. Before answering "can it…?" or settling for a workaround, look here: most of what a user wants to see is a setting, not something to build by hand. The other references say how to use these well; the MCP `guide` tool and each tool's description give the details.

## Find and read

- **Search** (`search`): words match anywhere in titles, bodies and tags (every word must match). In the query:
  - `"a phrase"`, `title:word`, `kind:board`, `#tag` or `tag:x`, `type:question`, `status:open`, a field (`priority:P1`), `in:<folder>` (at any depth).
  - Several values: `status:open,leaning`. A list item with spaces is quoted: `milestone:"M1 First playable",M2`.
  - Empty or set: `priority:none`, `priority:any`. Compare: `effort:>3`, `created:>=2026-06-01`.
  - Exclude with `-`: `-status:dropped`, `-draft`.
  - `OR` between two terms (`status:open OR #urgent`); parentheses group (`(type:idea #combat) OR (type:question status:open)`); `-( … )` excludes a group.
  - Only filters lists everything they match; `limit: 0` lists every hit; `preview: true` adds each document's first line (a digest in one call); `sort` by updated, created or title.
- The same syntax filters a Kanban view (`filter`), hides cards on a whiteboard (`set_board_options` `hide`) and lists cards on one (`read_board` `query`). The user types it in the app's search (Ctrl+K), coloured as typed, with suggestions.
- **Exact lines** (`grep`): text or a regex across the project, a folder or one document, with line numbers for `edit_body`.
- **Read** (`read_artifact`): `ids` for several, `body_only`, `outline` (headings with line numbers), `section`, `offset`/`limit`, `line_numbers`, `expand_embeds`.
- **Checkup** (`find_problems`): broken links, lone documents, questions about nothing, shared titles, empty documents, stray connectors and cards.

## Documents

- **Kinds** (`create_artifact` `kind`): document, folder (the only container), board (whiteboard), kanban, web (a live web page; `url`). Pictures, PDFs, video, audio and other files come in with `import_file`; an SVG drawing with `import_file` `svg`; a Mermaid flowchart becomes a whiteboard with `draw_mermaid`.
- **Links in text:** `[[id]]`, `[[id|label]]`, `[[id#^anchor|label]]`, indexed as backlinks. A line holding only `![[id|Title]]` embeds the artifact: a document's text, or a whiteboard or Kanban the user works in, in place, by double-clicking it.
- **Editing** (`edit_body`): replace a unique text, several replacements at once (`edits`), a line range, or `append`; `if_updated` refuses if the body changed since it was read. Anchors that links, relations or comments use are kept unless `drop_anchors`.
- **Splitting** (`promote`): a section becomes its own document, leaving an embed (or a link with `as_link`); its relations and comments follow. `anchor_block` gives a block its anchor, for links and relations to it.
- **Moving and the trash:** `move_artifact` (into a folder, after a sibling, first). `delete_artifact` moves to the trash with relations, comments and card placements; `list_trash` and `restore_from_trash` bring it back where it was. Deleting for good is done in the app.

## Templates: kinds of document, their fields and rules

- **A template is a kind of document** (`list_templates`, `read_template`, `define_template`): a document's `type` names its template. A template has a key, a name, a description, an `icon` (one of the names the tool lists) and a `color` that mark its documents in the tree and on cards, its fields, its rules, the `values` and `tags` new documents start with, and a `body`: the `##` sections they start with, each with a line on what goes there. `define_template` changes only what is given; `copy_from` starts a new one as a copy of another (a bug from an idea).
- **Fields** (`define_template` `fields`, by key; null removes one): kinds text, number, date, choice, choices, checkbox, link (to an artifact). Choice options have a label, a description and a colour; `open` accepts new values; `on_cards` shows the field on whiteboard and Kanban cards. The same key is the same field in every template that has it: one Kanban grouping, one search filter (`priority:now` finds ideas and bugs alike). A key another template has comes with its kind and options.
- **The status** is the field `status`, a choice whose options are the statuses in order. Each has a value, a label, a description (what it means: the app and `read_template` show it), a colour and optionally `strike` (the title struck through, for rejected things). `values: {status: ...}` names where new documents start.
- **Rules** (`define_template` `rules`), each on one field, one of a kind per field (given again, it replaces it; `remove: true` drops it), checked on every write, which is refused with the reason:
  - `moves`: the moves allowed between a choice field's values, each with `from` (values it leaves; omit for any), `to`, a `label` naming the action ("Publish", "Mark answered") and optionally `requires: "answer"` (the document must hold an `## Answer` section or be answered by a linked document). On the status it is the workflow; on another choice field, a stage that advances in steps (a build stage: not-built, in-progress, to-review, built). Without the rule any move is allowed.
  - `range`: `min`, `max` and `whole` on a number field (an estimate from 1 to 5, whole).
  - `needed`: the statuses (`when`) a document can't reach or stay in with the field empty (a decided idea needs its milestone). Where a template starts is never held back.
- **Changing status and values** (`set_fields`): a move with no direct transition goes through the values between in one call (proposal to decided through favoured), each requirement checked. `ids` sets many alike. `type: ""` makes a document plain again.
- **A document's fields of its own** (`own_fields` on `create_artifact` and `set_fields`, specs as a template's, null removes one with its value): any document, plain or of a template, can carry fields beside its template's, for what only it records (a playtest log's session number). They take no rules, and a key its template has is the template's. The same key as elsewhere is the same field, with its kind and options. When several documents need the same field, it belongs in their template instead.
- **Starting from a template**: `create_artifact` with `type` fills in the template's starting values, tags and body where not given (`blank: true` leaves them out). `apply_template` adds what an existing document lacks. A kind of document with stages of its own (a bug: reported, fixed, verified) wants its own template, with its own statuses and icon.

## Tags

- `list_tags`: every tag with its count, colour and description; tags without a description are marked.
- `describe_tag`: one sentence on what belongs under the tag, shown when the user hovers it. Give every tag one.
- `group_tags`: headings the tags are listed under in the app and in `list_tags` (by theme, area, kind…). They only organise the list: filters, searches and Kanban columns still use the tags themselves. Worth it once the tags no longer fit on a screen; a tag sits in one group at most. A group's `color` goes to its tags that have none of their own, so a theme reads at a glance on cards.
- `set_tag_color`: its colour. A card takes the colour of its first tag: `tag_artifacts` with `first: true` puts a tag first.
- `rename_tag`: renames everywhere, with its colour and the Kanban columns tied to it; onto an existing tag, it merges the two.
- `tag_artifacts`: adds and removes tags on many documents at once.

## Relations

- `link`: a typed relation (related, expands, questions, shapes, contradicts, depends-on, alternative-to, example-of, highlights, or the project's own), between documents or blocks (`from_anchor`, `to_anchor`), with a `note`; `links` makes many.
- `update_relation`: changes the type or note, or turns a relation round (`reverse`); `relations` changes many alike. `unlink` deletes one.
- `list_relations`: those of a document, of a type, or every relation of a type in the project (to find retired types).

## Kanbans

- **Create** (`create_artifact` `kind: kanban`): `template` priority (Now / Next / Later), questions (Open / Leaning / Answered) or empty; or give `columns` and `scope`.
- **Columns** (`set_kanban_columns`): plain columns hold cards in a chosen order (`place_on_kanban` with `position`; the order is the priority). A column ending in `#tie` shows every document with that value and sets it on a card dropped in: a tag (`Combat #combat`), a status (`Open #status:open`), a type (`Ideas #type:idea`) or a choice field's option (`Now #priority:now`).
- **Scope** (`set_kanban_scope`): what tied columns take in: a folder (any depth), any of some tags (`tag` or `tags`), any of some types (`type` or `types`). With several types, a status column holds every card with that status value, whatever its type; a card moved into it takes that status in its own type (refused if its type lacks it or its moves don't allow it), and a plain document takes the one scope type that has it.
- **Views** (`set_kanban_view`, shown as tabs in the app): one Kanban, several ways of looking at it. A view has:
  - `layout`: board, table or list.
  - `source`: the Kanban's cards (`board`) or every document in its scope (`scope`), placed on it or not.
  - `filter`: the search syntax, OR and groups included.
  - `group`: columns by status, type, tags, folder or a field; null keeps the Kanban's own columns.
  - `subgroup`: swimlanes by a second property (priorities across statuses).
  - `sort`: keys in turn, `-` for descending (`["priority", "-updated"]`); `[]` is by hand.
  - `properties`: what each card shows (on a table, its columns).
  - `hidden`: groups left out; `hide_empty`: groups and lanes without a card left out.
  - `delete: true` removes it. `read_kanban` with `view` reads the cards as a view groups them.
- **On a whiteboard:** a Kanban card shows the view picked (`kanban_view`), or only each group's count (`counts: true`), readable zoomed out.

## Whiteboards

- **Nodes** (`place_on_board`): an artifact card (documents, pictures, PDFs, videos, web pages, Kanbans, other whiteboards), text, a sticky note, a shape (rect, ellipse, polygon of 3 to 12 sides, with fill, outline, dash) or a frame (a titled area).
- **Frames:** nodes placed in one join it; a frame always fits what it holds, grows and pushes its neighbours aside, and closes the gap when a card leaves. Frames nest. `frame` places a node under what a frame holds; `fill: true` makes it as wide as the frame (a tracker across a section). `frame_on_board` frames nodes already placed; `update_board_nodes` with `to_frame` turns a rectangle into one.
- **Cards** (`update_board_nodes`): `fit` sizes a card to its text; `fit` with `lead` shows only the title and first paragraph; `show` picks the region of a nested board its card shows; `group` makes nodes move and scale as one (a shape and its label).
- **Connectors** (`connect_on_board`): between two cards, a connector draws a relation (reused or created); `line: true` draws a plain line or arrow, standing for no relation (diagrams), also to free points. `draw_relations` draws the relations among the cards present. `update_board_edges`: label, colour, curved or straight, bends, arrowheads, dash, width; turns a line into a relation and back.
- **Layout:** `arrange_on_board` (a grid), `arrange_as_tree` (mind maps, hierarchies), `arrange_by_connections` (connected things side by side), `tidy_board` (spreads overlaps), `scale_on_board` (everything bigger or smaller, layout kept), `copy_on_board` (reuse a diagram or legend, onto another board too).
- **What a board leaves out** (`set_board_options`): `hide` takes a search (`status:dropped,parked`, `#archived`); the matching cards leave the board and come back to their frame when they no longer match. `fold_answered` folds answered questions into the decision they shaped.
- **Seeing it:** `read_board` (`frames_only` for the outline, `frame` for one section, `query` for cards matching a search), `view_board` (a picture, of a region or around nodes).

## Comments

- `comment`: a new thread on a document, a block (`anchor`), quoted words in it (`quote`), or pinned to a whiteboard node or point; or a reply. `resolve_thread` (and reopen), `delete_comment`, `list_threads`.

## In the app, for the user

When the user asks how to do something themselves, the side panel's **View** tab holds the settings of what is shown:
- **Kanban:** layout, filter, group, swimlanes, sort, what cards show, documents shown, and the Kanban's scope and *Columns from…*.
- **Whiteboard:** which cards to hide (filter rules), folding answered questions, curved or straight connectors, the spotlight. Right-click a Kanban card to pick its view or show counts. Double-click an embedded whiteboard or Kanban to work in it in place.
- **Document:** properties in the page or in the side panel, a reading column or the full width (also the *Layout* button).
- The project menu holds the *Trash*.
