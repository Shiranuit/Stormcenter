/// The manual the MCP server's `guide` tool returns, one topic at a time.
/// The server's instructions only carry the rules; this carries the how.
library;

const guideTopics = <String, String>{
  'brainstorming': _brainstorming,
  'model': _model,
  'fields': _fields,
  'templates': _templates,
  'tags': _tags,
  'links': _links,
  'questions': _questions,
  'whiteboards': _whiteboards,
  'kanbans': _kanbans,
  'planning': _planning,
  'diagrams': _diagrams,
  'comments': _comments,
  'code': _code,
};

const guideIndex = '''
Stormcenter guide. Call guide with one of these topics (or "all"):

- brainstorming: how to brainstorm well here. Read it before adding ideas.
- model: folders, documents, media, what goes where.
- fields: templates (the kinds of document), their fields, the status among them, and rules.
- templates: a template's text, the skeleton new documents start from, and bringing old ones in line.
- tags: free labels, colours, descriptions.
- links: inline links, embeds, block anchors, typed relations and what each type means.
- questions: asking, answering, parking and deciding. The answer lives in the question's own document.
- whiteboards: cards, frames, groups, connectors and relations, pictures, nested boards, arranging and tidying, pinned comments.
- kanbans: tied and plain columns, templates, scope.
- planning: tracking the work: milestones, priorities, a project Kanban and one per section.
- diagrams: flowcharts, maps and schemas with shapes, lines, arrows, frames within frames, groups and pictures.
- comments: threads, replying, resolving, deleting.
- code: working from a codebase alongside the design.''';

const _brainstorming = '''
# Brainstorming in Stormcenter

A good Stormcenter project is one you can think with: distinct ideas, each in its own document, connected by meaningful relations, with every open point recorded as a question. Quality matters far more than volume: a few sharp, concrete, well-linked ideas are worth more than a page of generic suggestions.

## 1. Understand before writing
- Call project_overview, then search the topic with several wordings (synonyms, the user's own terms). Read the closest documents in full, with their relations (list_relations) and their open questions (search type:question status:open, and status:leaning).
- Look for what is already settled (status:decided) and what was rejected (status:dropped): decided documents are the fixed points new ideas build on, and dropped ones record what was tried and why it was set aside. An idea that conflicts with a decided document, or resembles a dropped one, says so and links it (contradicts, alternative-to).
- Read the parked ideas on the topic (status:parked): they were deferred on purpose and may be what the topic needs now.
- Reuse the project's vocabulary: the names of things, its templates and their fields (list_templates) and the existing tags. Search and links only connect ideas that use the same words.

## 2. Diverge: several genuinely different ideas
- Produce distinct alternatives, not variations of one idea. If two ideas differ only in a number, they are one idea with an open question.
- Push past the obvious first answer: consider the opposite approach, a constraint taken to the extreme, how another genre or medium solves it, what would make it simpler.
- Every idea must be concrete: a specific mechanic, rule, place, character or scene, with an example of how it plays or reads. Avoid filler such as "balance it carefully", "add more variety", "consider the player experience": these are not ideas.

## 3. One idea per document
- Title: the idea itself, short and specific ("Parry refunds stamina on a perfect timing"), never a container ("Ideas about parrying", "Misc thoughts").
- Body, in this order and in few words:
  1. The idea in one or two sentences.
  2. Why: the goal or problem it serves, linked to the document that states it.
  3. How it works or plays: a concrete example or scenario, with numbers when they matter.
  4. Consequences and costs: what it changes elsewhere, what it makes harder.
  5. Open points: each becomes a question (create_artifact with about), not a bullet left in the text.
- Where it came from (the sources, who decided it) goes in closing lines at the end, never in the first sentence: cards show the first lines.
- A document follows its template (list_templates): create_artifact with its type fills in the template's sections, and apply_template brings an older one in line.
- Put it in the folder of its topic. If the user's document already holds the idea in a section, promote that section rather than copying it.

## 4. Connect everything
- Every new document gets at least one typed relation to what it comes from (see guide links): expands, alternative-to, depends-on, contradicts, example-of. Use related only when nothing more precise is true.
- Mark rival ideas alternative-to each other, so the choice is visible.
- When an idea conflicts with an existing document, link it contradicts and ask a question about the conflict.

## 5. Converge through a question
- A choice between alternatives is a question: ask it ("Which parry model fits the stamina economy?") about the source idea, and put the comparison in its body: what each alternative is best at, what it costs, what it depends on, linking each one. The comparison then lives in one place, not inside one of the rivals.
- The choice is recorded by answering that question, with shapes linking the chosen idea, and setting that idea's status to decided and the others' to dropped (or parked), with set_fields. The decided idea ends with a "Shaped by:" line linking the question.
- When the decision would only repeat the answer, no decision document is written: the answered question is the record.

## 6. Make it visible
- Lay the result out on the topic's whiteboard (see guide whiteboards): the source in the middle or on the left, alternatives side by side, questions next to what they are about, connectors for the relations.
''';

const _model = '''
# The model

Five structures, one job each:
| Structure | Job | Answers |
|---|---|---|
| Folders | Storage only | Where is this file? |
| Links and relations | Meaning | What is this about, what depends on what, which answer shaped what? |
| Tags | Cross-cutting categories, coloured | What kind of thing is this? |
| Whiteboards | Thinking spatially | How do these ideas fit together? |
| Kanbans | Order | What comes first? |

- Every artifact has an id, a title, a kind, a folder (parent, null at the top level), tags and a markdown body. A document also has a type (idea, question, or one of the project's), a status from its type, and field values: see guide fields.
- Kinds: folder, document (markdown), board (whiteboard), kanban, web (a web page: its url, shown live in the app on Windows; its body is notes), and media: image, pdf, video, audio, file. A media artifact's body is its description: write there what it shows, so it can be found and reasoned about. read_artifact returns images as images.
- Only folders hold other items. A document never contains documents; related documents are linked. A document lives in exactly one folder but can sit on any number of whiteboards and Kanbans.
- Folders are for storage by topic (Combat, World, Characters...). Do not use folders to express status or priority: that is what statuses, fields and Kanbans are for. A folder's body is an optional description of what belongs in it.
- New things go in the folder of their topic. Something created from a whiteboard or a Kanban goes in that board's folder.
- Long markdown can be split: promote turns a heading section or a block into its own document and leaves an embed (or, with as_link, a link) in its place. Relations and comments on the moved blocks follow it.
- delete_artifact moves an artifact (and, recursive, a folder's contents) to the project's trash, with its relations, comments and board placements; links to it elsewhere then show as broken. list_trash shows what the trash holds and restore_from_trash puts a deletion back where it was, cards included; deleting for good is done in the app. A rejected idea is usually better tagged dropped: it stays visible as history and keeps its links.
- edit_body changes a document in place and leaves the rest, its anchors and the comments on it untouched: an exact passage (old_text, once, or replace_all), several passages at once (edits, all or none), a range of lines (start_line, end_line, as read_artifact line_numbers shows them), or text appended at the end. update_artifact with body replaces everything. Pass if_updated (the stamp read_artifact gives) when editing by lines, so an edit made in the app meanwhile is not overwritten.

## Finding and reading
- search finds documents: words anywhere, "a phrase", title:word, filters (kind:, tag: or #tag, type:, status:, a field), key:none for an empty field, in:<folder> for a section, and -to exclude (-status:dropped). sort: updated lists what changed lately. The reply says how many match in all.
- grep finds lines (text or a regular expression) with their line numbers, in the project, a folder or one document: the way to find every mention of a name before renaming it, or the exact lines to edit.
- read_artifact reads one document, or several (ids). For a long one: outline (its headings with line numbers), section (one heading's section), offset and limit (a range of lines). Its header lists the links in its text (broken ones marked) and the boards and Kanbans showing it.
- find_problems is a checkup: broken links, documents alone, questions about nothing, twins, empty documents.
- link (links) and set_fields (ids) take many at once.''';

const _tags = '''
# Tags

- Tags are free labels: a theme a document touches across folders (combat, lore, ui, boss...). Anything with a fixed set of values (a status, a priority, a milestone, a category) is a field instead: see guide fields.
- Tags are lowercase words without #; spaces become hyphens ("core loop" becomes core-loop). Shown as #tag in the app.
- list_tags gives the tags in use, with counts, colours and descriptions. Two tags that mean the same thing (enemy and enemies) split the project in two; rename_tag onto an existing tag merges them, carrying the colour and the Kanban columns tied to it.
- Each tag can have a description (describe_tag), shown when the user hovers the tag. It says what belongs under it.
- Tags can be listed under groups (group_tags), headings by theme or area that only organise the list; list_tags shows them.
- Each tag has a colour (set_tag_color, else a stable colour from its name). A card on a whiteboard takes the colour of its first tag, so put the most telling one first; its status shows as a separate badge.
- tag_artifacts adds and removes tags on many documents in one call, keeping their other tags; with first, the added tags go first (a card takes the colour of its first tag).
- search tag:x lists everything with a tag; combine with words, kind:x, type:x, status:x or a field (priority:P1).''';

const _fields = '''
# Templates, statuses and fields

A template is a kind of document: a document's type names its template. The template holds the fields its documents carry (the status is one), the rules on those fields, the values and tags they start with, and their skeleton text. Everything is checked: a document can't be in a status its template doesn't have, move between statuses its rules don't connect, or hold a value a field or rule refuses. list_templates shows them all; read_template one in full.

## Statuses
- question: open, leaning (a tentative answer, written under ## Leaning; still open), answered (the answer is written under ## Answer). Made by create_artifact with about; answered by writing the answer, then set_fields status answered.
- idea: proposal, favoured (preferred so far), decided (settled by the user), parked (deferred on purpose), dropped (rejected, kept as history; its title is struck through, and a line in it says why).
- A document without a type is a plain note. Any document can also carry fields of its own (own_fields on create_artifact and set_fields), without rules, for what only it records; a field several documents need belongs in their template. Give ideas the type idea; a document that only lists candidates or holds source material suits a template the project defines for it.
- A status changes only by its template's moves: set_fields with status. A status further on is reached in one call through the statuses between (the shortest chain of allowed moves, each requirement checked). The reply lists the moves open next and the statuses further on. A question can't become answered before its answer is written (or it is linked to what it shaped).

## Fields and rules
- define_template adds a template (lore-page, catalogue, source...) or changes one, field by field. The status is the field "status", a choice whose options are its statuses in order, each with a description saying when it applies. Keep statuses few.
- Kinds of field: text, number, date (YYYY-MM-DD), choice (one option), choices (several), checkbox, link (another artifact's id). Choice fields list their options, each with a description; open: true accepts new values too. on_cards shows it on cards.
- The same key is the same field in every template that has it: a Kanban grouped by priority holds ideas and bugs alike, and priority:P1 finds both. Give it the same kind everywhere.
- Rules, each on one field: moves (a choice field changes value only along the moves listed, through the values between in one go: the status, a build stage not-built, in-progress, to-review, built; a first value, or none, is always allowed), range (a number field's min, max, whole), needed (the field can't be empty in the statuses listed: a document can't move into one with it empty, nor be made there, nor lose the value there; its first status is never held back).
- Set values with set_fields (fields: {"priority": "P1"}; null removes one), or when creating a document (create_artifact fields).
- Fields are for what the project sorts, groups or filters by: priority, milestone, owner, area. Kanban columns can be tied to a choice field's values, and search filters by them (priority:P1).
- Don't define a field for something one document needs: that belongs in its text.''';

const _templates = '''
# Template text

A template's body is the skeleton of its documents, usually the ## sections every such document should have. Documents of one kind that share sections are easy to read, compare and keep complete.

- list_templates shows each template with its sections; read_template one in full.
- create_artifact with a type starts a document from its template: everything not given comes from it (a body given replaces the template's; blank: true leaves the body, tags and values out).
- define_template with body sets it: the ## sections, each with a line saying what goes there, which the writer replaces. Keep a template to the sections every document of its kind needs: a section that is often left empty doesn't belong in it. copy_from starts a new template as a copy of another (a bug from an idea).
- apply_template brings an existing document in line: tags, unset fields, and the missing sections appended at the end, each with the template's line under it. It never changes or removes what the document has, so moving existing text into the new sections is a separate edit (edit_body).
- When a template changes, documents made from it don't: apply_template brings them in line.''';

const _links = '''
# Links, anchors and relations

Three kinds of connection, each for its own purpose.

## Inline links (in the text)
- [[id]], [[id|label]] and [[id#^anchor|label]] inside a body. Use them where the prose refers to another document, as in a wiki. They are indexed as backlinks: the target lists who links to it.
- A line holding only ![[id|Title]] embeds another document (transclusion); promote leaves these behind. read_artifact with expand_embeds reads them inline.
- The app renders [[id|Title]] as a link wherever it appears: in documents, comments and the agent's replies in its Claude panel.

## Block anchors
- A block (paragraph, list item, heading section) can carry an anchor ^abc123 at the end of its last line. anchor_block returns a block's anchor, adding one if needed.
- Point relations, questions and comments at an anchor when they are about one sentence or section rather than the whole document.

## Typed relations (the graph)
- link creates a relation from one artifact (or block) to another, with a type and an optional note. update_relation changes its type or note, or turns it round (reverse), for one relation or many (relations); unlink removes it, and the connectors that drew it. list_relations shows a document's relations and backlinks; with type and no id, every relation of that type in the project.
- Relations are the structure of the brainstorm: they show on the document, and as connectors on whiteboards. Prefer a precise type, and read the direction as a sentence, from → to:
  - A expands B: A develops B in more detail (a sub-idea, a mechanic of a system).
  - A depends-on B: A only works if B exists or holds.
  - A contradicts B: A and B cannot both be true; there should be a question about it.
  - A alternative-to B: A and B are rival answers to the same need.
  - A example-of B: A is a concrete instance of the general idea B.
  - A highlights B: A draws attention to something in B (often a block).
  - A questions B: A is a question about B. Made by create_artifact with about; do not create it by hand.
  - A shapes B: the answer of question A shaped document B (the decision it led to, or the idea it changed). Made with link, type shapes, when the question is answered.
  - A related B: a connection with no more precise meaning. Use it last.
- Add a note when the reason for the relation is not obvious.''';

const _questions = '''
# Questions, answers, parked and decided ideas

Open points are first-class: never leave a question buried in prose or a "TODO" bullet. Each becomes its own document so it can be listed, answered, placed on boards and tracked.

## Asking
- Use create_artifact with about, always (the type is question then):
  - title: the question, phrased as a real question ending with "?". Make it specific and decision-shaped: "Should a perfect parry refund stamina?", not "Stamina?" or "Thoughts on parrying".
  - about: the id of the document the question was raised from or is about, and about_anchor when it concerns one block. This is essential: the question is linked to its origin (relation question --questions--> document), shows on that document's page under QUESTIONS, and is filed in that document's folder. A question without about is only right when it truly concerns nothing in particular.
  - body: why it matters, the options considered so far, and what would settle it. This is the start of the question's own document. The question template fills in what isn't given, like for any document.
  - parent: by default the folder of the document it is about. A project that keeps a Questions folder per section: parent "Questions" files it in the one nearest that document. A path of titles works too (Combat/Questions).
- Never create a question without about (type question alone), or by writing a document titled with a question: it would have no link to its origin.
- One question per document. If a question has parts, ask them separately and link them depends-on where one needs the other.

## Answering
- The answer belongs in the question's own document, below its details. The question document is the record of the discussion and its outcome; do not create a separate "answer" document.
- To answer: write the answer under ## Answer in the question (edit_body with append), then set_fields status answered. The move is checked like any status change: the question type's "Mark answered" requires an answer, so it is refused until the ## Answer section has text or the question shapes a document. The reply lists the moves open next.
- When the answer leads to a decision, or changes an idea, that document holds the design and the question holds the answer that led there. link them with type shapes (question to document; links for several) before moving the status. Several answers can shape one decision. When the decision would only repeat the answer, there is no decision document: the answered question is the record.
- A tentative answer goes in the question's document under ## Leaning, and the question moves to status leaning (set_fields): it stays open, and lists show it apart from questions with no answer at all. A passing suggestion fits in a comment instead.
- When an answer changes another document, that document is updated and linked from the question with shapes, so the reason for the change can be traced.
- set_fields status open puts an answered question back to open; what it shaped stays linked.
- On a Kanban with status columns, moving a card follows the same transitions: a question can't move to Answered before its answer is written.

## Parked, decided, dropped
These are statuses of ideas (type idea), set with set_fields.
- Parked: an idea worth keeping but not now, in its topic's folder, linked related to where it came from. The app lists all of them in its Parked tab.
- Decided: the idea is the chosen option and is settled.
- Dropped: the idea was rejected; it stays, with a line saying why, so it is not proposed again.''';

const _whiteboards = '''
# Whiteboards

A whiteboard is for thinking spatially: how ideas fit together. It is a view: removing a card removes it from the board, never the document.

## Nodes
- artifact: a card showing a document (its title, tags and text), an image, a PDF page, a player, a web page, a Kanban, or another board (boards nest, each with its own pan and zoom; show in update_board_nodes sets the region of the nested board its card shows). Default size 320x220. In the app, a nested board, a Kanban or a web page can be used in place on its card.
- sticky: a short note in colour, for quick thoughts that do not deserve a document yet. Default 180x180.
- frame: a titled group of nodes, its members (frame_on_board makes one around nodes already placed; read_board lists each frame's members). Frames nest: frame_on_board given frames makes a frame around them, so a topic frame can hold one subframe per subtopic. It is drawn under everything, its title stays readable at any zoom, and it always fits around its members, growing and shrinking as they move or resize; a size or place given to a frame that holds something is replaced by that fit. A frame that grows moves aside what lay below it (or to its right) at its level, keeping the gap between them, so a row of frames under a growing one stays clear; a card removed from a frame closes its gap (remove_from_board). Given a frame without x/y, a node goes under what the frame holds, inside its padding; fill makes it as wide as the frame's inside. Moving it moves its members. A node placed or moved into a frame's area joins it, and one moved out of it leaves; frame in place_on_board and update_board_nodes sets it outright. Its colour is the topic most of its cards share unless one is set. An empty frame is 800x600 by default.
- group: nodes that share a group id (group in update_board_nodes; read_board shows it) are picked, moved and scaled as one in the app. A group draws nothing and holds no place: a frame shows a cluster, a group keeps a drawing together (a shape with its label, say).
- text: a free label. Default 240x60. A leading # or ## makes it a heading; other markdown shows as typed.
- shape: rect, ellipse or polygon (sides 3 to 12, a corner at the top: 3 a triangle, 4 a diamond, for a decision; "triangle" and "diamond" are taken as names too), with optional text, for flow diagrams; its outline solid, dashed or dotted (dash). Default 160x100. A shape does not hold anything: group with a frame, not a rectangle (a rectangle drawn over cards hides their connectors).
- Coordinates are in board units: x to the right, y downward. read_board gives every node's position and size.

## Connectors
- A connector between two artifact cards stands for a typed relation (see guide links), so the board and the documents stay in sync. connect_on_board reuses the relation already joining the two documents (of relation_type, when given) and follows its direction; only when there is none does it create one (relation_type, default related). Pick the type deliberately. A relation is drawn once per board.
- draw_relations draws every relation between the cards already on a board, in one call: plain connectors between two cards are tied to their relation, and missing ones are added.
- connect_on_board takes many connectors at once (connections).
- Deleting a connector deletes its relation; taking a card off the board keeps its relations.
- Between stickies, text, shapes or frames a connector is only a drawing. A label can say what the arrow means.
- For diagrams, draw lines (connect_on_board with line: true): a drawn line stands for no relation even between two cards, its ends can be nodes or free [x, y] points, and heads sets its arrowheads (none, end, start or both). The user can turn a line between two cards into a relation, and back. Removing a node leaves the lines drawn to it in place, ending where it was.
- draw_mermaid turns a Mermaid flowchart into shapes and lines (subgraphs as frames), laid out for you: on a new board whose notes keep the source, or on an existing one. It is the quickest way to draw a process or a decision tree.
- Shapes take a fill (color; "none" for an outline only), an outline colour (stroke) and strokeWidth; texts, shapes and stickies take a fontSize.
- A relation's connector takes its type's colour (shapes green, expands blue, questions amber, contradicts red, depends-on purple, alternative-to orange, example-of teal, related grey). Connectors are curved by default.
- update_board_edges changes a connector's label, colour, style (straight or curved) and the points it bends through. Route a connector around cards it would cross with one or two points rather than many; moving a connector's two ends together moves its bends, moving one alone drops them.
- The app draws connectors that cross from one frame to another faintly, and highlights those of the selected cards.

## Colour
- A card takes the colour of its first tag; its status shows as a badge (and as the outline when zoomed far out), and fields marked on_cards show as small badges too. A colour set on the node (update_board_nodes color: yellow, orange, pink, purple, blue, green or gray; nothing else shows) overrides it on this board only; use that sparingly, for emphasis.

## Layout
- Read the board first (read_board) and work with its existing arrangement: place new cards near what they relate to, in free space, never on top of other nodes.
- view_board draws the board (or the part around some nodes) as a picture, with ids and a grid in board units, pictures included, without moving the user's view. The whole of a large map comes as an overview (cards as coloured blocks, each top frame with its count of cards and open questions): look at it for the big picture, whether sections are balanced, related ones near each other, connectors short. Around a frame, it reads the cards: whether a diagram reads well, arrows tangle, a frame is lopsided.
- find_problems lists the layout faults a picture would show, per board: cards overlapping, document cards hiding text, nodes lying on a frame that doesn't hold them, frames touching, connectors running across frames. Run it after rearranging.
- update_board_nodes resizes cards (w, h), or fits a document card to its text (fit).
- Leave about 40 to 60 units between cards. Group by theme into frames (frame_on_board), one per cluster.
- arrange_on_board lays nodes out in an even grid; given a single frame, it lays out what the frame holds and fits the frame around it. tidy_board spreads apart whatever overlaps on the whole board (inside frames first, growing them). Use them instead of computing coordinates by hand. tidy_board moves only what overlaps, by the shorter way out (right or down), so a careful layout or a diagram keeps its shape. arrange_on_board with order given follows the order of the ids (or of the frame's members) instead of where they stand.
- set_board_options with hide (a search: status:dropped,parked) takes the cards of what it matches off a whiteboard, now and whenever a document comes to match, closing their gaps; each comes back to its frame when it no longer matches. Use it rather than removing cards by hand when a rule like "dropped stays in the tree, not on the map" holds for the whole board.
- set_board_options with fold_answered lets a whiteboard leave answered questions out: the decided document it shaped stands for it on the board (and says so in a "Shaped by:" line); an answer that only refined an idea keeps its card, and the question stays in the project and the Questions Kanban. A board about the current state of a design reads better folded; one about how the choices were reached reads better with the questions shown.
- arrange_as_tree lays out what hangs from one card as a tree: the root where it is, each level a column to its right (or a row below it), each parent centred on its children. It suits an idea and the ideas that expand it, a mind map, a hierarchy, a tech or skill tree. Connect first (relations or lines), then arrange.
- arrange_by_connections lays a board (or one frame) out by its connectors: a question or note with a single link sits right below what it is about, connected cards end up side by side, frames with many links between them end up near each other, and connectors cross less. It reorders things, so it suits a board that grew messy; tidy_board keeps the layout as it is.
- scale_on_board makes cards larger or smaller as one piece (a frame, a selection, or the whole board) and keeps the layout: same rows, same proportions, gaps scaled too. Cards of one size lay out cleanly; when they are too small to show their text, scale them rather than resizing each.
- Put the source idea at the centre or on the left, the ideas that expand it around or to its right, rival alternatives side by side at the same height, and each question right next to the card it is about.
- Without x/y, place_on_board lays the new nodes out in rows to the right of the existing content: fine for a quick drop, then frame and arrange them.
- A document card's height is only known once placed: rather than giving cards coordinates by hand, put them in a frame and let arrange_on_board lay the frame out. Frames grow as they are arranged: read the board again before placing anything beside them.
- copy_on_board copies nodes, with their frames' contents and the lines among them, on the same board or onto another: a legend, a diagram, a layout to reuse.
- Without w and h, a document card is 480 wide and as tall as its text (estimated), up to 720: every card the same width, so they line up in columns. A Kanban card shows all its columns (about 300 a column). Give w and h only to override that.
- Cards draw documents, Kanbans and web pages at board scale, like the text of every other card: a bigger card shows more of it, not larger. Pictures, videos and nested boards fit their card instead.
- A card's text is cut off (faded) when it is longer than the card; the user can fit cards to their content in the app, or open them by double-clicking. Keep cards to the point.
- Keep a board to one topic. For a large topic, nest smaller boards inside a main one.

## Comments on a board
- A thread on a document card is that document's thread. A thread can also be pinned to a node (comment with node) or to a point (x, y) on the board.

See guide diagrams for drawing with shapes, lines and pictures.''';

const _kanbans = '''
# Kanbans

A Kanban is for order: what comes first. Columns left to right, cards top to bottom by priority. Several Kanbans can order the same documents differently.

- Templates when creating one (create_artifact kind kanban, template): priority (Now / Next / Later, plain columns), questions (Open / Leaning / Answered: the folder's questions by status), or empty.
- Two kinds of column:
  - Tied: shows every document carrying a value (within the board's scope): a status (#status:open), a type (#type:idea), a choice field's value (#priority:P1) or a tag (#combat). Moving a card into it gives it that value: a status by its type's transitions, a tag in place of the board's other column tags. A document matching two columns shows in the leftmost.
  - Plain: cards added by hand, for an order that matters on this board only.
- Scope (set_kanban_scope): a folder, a tag and/or a type, so tied columns only pull in matching documents.
- set_kanban_columns takes titles left to right; end a title with #tie to tie it ("Open #status:open", "P1 #priority:P1"). Existing titles keep their cards; nothing is lost when columns change.
- create_artifact with kind kanban takes columns and scope, so a tracker is one call. place_on_kanban adds or moves a card (column and position) and answers with that column only; remove_from_kanban takes it off. read_kanban shows the columns and their cards.
- Moving a question's card to Answered is refused until its answer is written: write it first, then move the card or set the status.
- A Kanban can sit on a whiteboard as a card (place_on_board with its id), shown live there.
- See guide planning for tracking a whole project with Kanbans.''';

const _planning = '''
# Planning: what is left, what comes first, by when

Statuses say where each document stands; fields and Kanbans turn that into a plan. Tracking lives in tied columns, so a board stays right by itself: answering a question or deciding an idea moves its card.

## The pieces
- Priority: a choice field (define_template fields priority, on_cards: true) in each template that is worked on (idea, question, and any task template), with few options, each described: now / next / later, or P1 / P2 / P3.
- Milestone: a choice field whose options are the milestones in order (m1-prototype, m2-vertical-slice...), each described by what it delivers. If the project already has such a field (a phase, a release, a build plan step: list_templates), use it rather than adding a second one.
- Work that is neither an idea nor a question ("Write the biome catalogue", "Draw the region map") can be a template of its own: define_template task with a status field of todo, doing, done (and dropped), each described. Ideas and questions remain the main units: a task is for doing something, not for deciding it.
- Folders are the sections of the project (Story, Biomes...). Section Kanbans are scoped to them.

## A Kanban per section
In each section folder, one Kanban scoped to the folder (set_kanban_scope folder) that shows its whole state, columns left to right from undecided to settled, for instance:
  Open questions #status:open | Leaning #status:leaning | Proposals #status:proposal | Favoured #status:favoured | Decided #status:decided
and, with tasks: To do #status:todo | Doing #status:doing | Done #status:done.
- Within a column, the order is the priority: place_on_kanban with position puts the most pressing first. Priority and milestone show on the cards (on_cards).
- A question that blocks progress is marked priority now and placed at the top of its column.
- Name it after its section ("Story and magic: tracker") and keep it next to the section's whiteboard.

## The project Kanbans
At the top of the project, scoped to its root folder, for the macro view:
- Roadmap: one column per milestone, tied to its value (M1 #milestone:m1, M2 #milestone:m2...). It shows what each milestone still needs, across sections. Cards keep their status badge, so what is still open within a milestone reads at a glance.
- Priorities: Now #priority:now | Next #priority:next | Later #priority:later: what to work on, across sections.
- A scope with a type (set_kanban_scope type question) gives a project-wide view of one kind: all the open questions, say.
- Views (set_kanban_view) show a Kanban's cards another way, as tabs in the app: grouped by status, type, tags, folder or a field (group), with swimlanes (subgroup), filtered (the search syntax), sorted, as a board, a table or a list, some groups hidden. read_kanban lists them and, with view, reads one. On a whiteboard, a Kanban card shows the view named in kanban_view, and counts: true shows only each group's count (place_on_board, update_board_nodes).
- A card shows in only one column per Kanban (the leftmost it matches), and the same document shows on every Kanban whose columns match it: section Kanbans and project Kanbans never need copies.

## Keeping it current
- Moving a card on a tied column sets the value (a milestone, a priority, a status by its transitions); set_fields does the same from anywhere.
- When a question is answered or an idea decided, its card moves by itself. Review the "now" column and promote the next items when it empties.
- A milestone that is reached is a decision about the project: say so in a comment on the roadmap, or in an overview document, rather than deleting its column while cards remain in it.''';

const _diagrams = '''
# Diagrams

A whiteboard draws as well as it arranges: processes, decision trees, maps of a system, timelines, schemas of a place. Drawn parts (shapes, text, lines) stand for nothing in the graph; cards and their connectors are the documents and their relations. A diagram usually mixes both: the drawing explains, the cards it points at hold the design.

## Quickest: Mermaid
- draw_mermaid turns a Mermaid flowchart (graph TD / LR, with nodes, labelled edges and subgraphs) into shapes, arrows and frames, laid out. Its shapes follow the same meanings: ([start or end]) an oval, [step] a rect, {decision} a diamond, {{system}} a hexagon. Use it for anything that is boxes and arrows: a game loop, a quest flow, a state machine, a decision tree. The source is kept in the new board's notes.

## By hand
- Shapes: rect for a step or a thing, ellipse for a start, an end or an event, diamond (a polygon of 4) for a decision, triangle for a warning or a direction, hexagon for a system or a resource. Size them for their text: at the default size (fontSize 15) a character takes about 8 board units and a line about 20, so a 200x100 rect holds three lines of some 22 characters; a diamond or an ellipse needs about half again as much, since its text sits in its middle. fit in update_board_nodes sizes a shape for its text, and read_board notes a shape whose text needs more room than it has: trust those over a zoomed-out view_board, whose text doesn't shrink with the scale. Keep labels short: a step, not a sentence.
- Colour carries meaning, kept to a few: a fill per kind of step, "none" for an outline, dash: dashed for what is optional or uncertain, dotted for what is planned. Say what the colours mean in a legend (a small frame holding a sample of each with a text beside it), once per board.
- Lines: connect_on_board with line: true and heads (end for an arrow, both, none for a plain line); a label on each branch of a decision (yes / no). Ends can be free points ([x, y]) to point at an area rather than a node. update_board_edges bends a line through points and makes it straight or curved.
- Text nodes for titles (# Heading) and notes on the drawing.
- Trees (a hierarchy, a tech tree, a breakdown of a system): draw the nodes and lines anywhere, then arrange_as_tree from the root, direction right or down.
- Groups: a shape and the texts or small shapes that belong to it share a group (group in place_on_board or update_board_nodes; a line too, in update_board_edges), so they move and scale as one.
- Frames for structure: one frame per part of the diagram (a phase of a loop, a region of a map), and frames within frames for parts of parts. A rectangle drawn around things can become a frame (update_board_nodes to_frame).

## Diagrams and documents together
- Put the cards a diagram is about beside it, in their own frame, and point at them: a line from a step to the card that designs it. When a line between two cards does stand for a relation, update_board_edges relation_type turns it into one (and drawing: true turns a connector back into a drawing).
- A diagram worth reusing (a legend, a standard loop) is copied with copy_on_board.

## Pictures
- Images are artifacts: import_file brings in a local picture (png, jpg, gif, webp, bmp, svg), or makes an SVG drawing from its source (svg), then update_artifact writes in its body what it shows, so it can be searched and reasoned about. read_artifact returns it as an image, or an SVG as its source; view_board shows an SVG card as a label only, while the app draws it.
- Place it on a board as a card (place_on_board with its id), sized to its proportions (w and h), with a text caption grouped with it, in the frame of what it illustrates: a mood picture beside the biome it sets, a sketch beside the mechanic, a reference beside the question it informs.
- view_board shows pictures as they lie on the board.

## Check the result
- view_board around the diagram after drawing: text cut off in a shape and arrows crossing show there; find_problems lists overlaps, nodes off their frame and frames touching. Fix them (update_board_nodes w/h, update_board_edges points, tidy_board) before moving on.''';

const _comments = '''
# Comments

- A thread hangs on a document, on one of its blocks (anchor), on a few words within a block (quote), or on a whiteboard (pinned to a node or a point). On a document page it shows beside the block; on a board, as a bubble on its node.
- Threads hold notes and requests about the content, separate from the content itself: a remark on a document's text lives in a thread on that block, not in the text.
- list_threads shows the open threads, for one artifact or the whole project (include_resolved for the rest).
- comment with thread set replies inside an existing thread; without it, it starts a new one.
- resolve_thread closes a thread: it disappears from the open threads and the badges on cards, and stays as history.
- delete_comment deletes one comment (its id is in list_threads), or a whole thread: for a comment written by mistake or a thread that no longer means anything. A settled discussion is resolved, not deleted.
- In the app, a comment mentioning @claude starts the app's own agent on that thread; such a thread may already carry its reply.
- Comments written through these tools are attributed to claude.''';

const _code = '''
# Design and code

When Stormcenter holds the design of a codebase (for example, a game):
- The design of a feature is found by searching for it, then reading its documents with their relations, open questions and decided ideas. Decided ideas are the settled design.
- A gap or a conflict between the code and the design is a question about the design document (or block) concerned, made with create_artifact and about, stating what the code does or needs and what the design says. It then shows on that document and in the Questions list until it is answered.
- What was built for a decided idea fits in a comment on its document, linking the design to its implementation without mixing code details into the design text.''';
