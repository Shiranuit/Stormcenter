# Whiteboards

Whiteboards follow thinking, not folders. A project has **one map**, and **topic boards** only where a topic needs room of its own. Read `guide whiteboards` for the tool details.

## Which boards to have

| Board | Holds | When |
|---|---|---|
| The map (root folder) | Every section as a frame, subframes by subtopic, the Start here frame | Always, exactly one |
| A topic board (section folder) | One topic in depth: a diagram, a comparison, a tree, a timeline, a map of a place | When a subframe passes about 15 cards, or the topic needs a drawing or a layout of its own |

**Raw sources never go on a whiteboard**, the map included: once processed they aren't updated, and the ideas drawn from them are what the boards show. They stay in their Sources folder (see project-tree.md), unless the user asks to see them on a board. When reorganising a map that holds source cards, take them off with `remove_from_board`.

A whiteboard per section would only repeat the folders, and relations between sections would vanish from sight. Each topic board sits as a nested card in its subframe on the map. Use `update_board_nodes` with `show: [x, y, w, h]` to frame its most telling part. The map then keeps the topic's core cards (decided ideas, open questions), and the topic board holds the detail. A card can be on both.

## The map

```
+- Start here -------------------+   +- <Section A> ----------------------------------------+
| Glossary                       |   | +- <Subtopic 1> ---------+ +- <Subtopic 2> --------+ |
| [Roadmap Kanban]               |   | | Decided idea           | | Idea      Rival idea  | |
| Main plan                      |   | | Open question?         | | Which of the two...?  | |
+--------------------------------+   | +------------------------+ +----------------------+ |
                                     | [<Section A>: tracker] (Kanban)                      |
                                     +------------------------------------------------------+
+- <Section B> -------------------------------------------------------------------+
| +- <Subtopic 3> ------------------+ +- <Subtopic 4> ----------------------------+ |
| | Core idea    Idea expanding it  | | Idea        Idea        Open question?    | |
| +---------------------------------+ +-------------------------------------------+ |
| [<Topic board>] (board)    [<Section B>: tracker] (Kanban)                        |
+---------------------------------------------------------------------------------+
```

- **Start here:** the Glossary, the Roadmap Kanban, the project's main plan, and any overview document it has. Put it top left.
- **One frame per section**, titled like its folder. Lay out sections that relate most next to each other.
- **Subframes by subtopic,** three to six per section, each named for what its cards share ("Pricing tiers", "The villain's arc", "Sampling method"). Don't make subframes by status ("Decided", "Open"): the badges and the tracker already show status.
- **Inside a subframe:** the source or decided core first, the ideas that expand it beside it, rivals side by side, and each question right below the card it is about.
- **The section's tracker and its topic boards** go as cards in the section frame. A Kanban card shows its columns at board scale, all of them by default (about 1,550 wide for five). In a section frame, give it `w: 620` to show the first two columns, or `fill: true` (with `frame`) to make it as wide as the frame's inside, on a row of its own under what the frame holds. `counts: true` shows only each column's count, in tiles that grow with the card (readable on the whole map), and `kanban_view` picks one of the Kanban's views.
- **Size.** Keep a subframe to about 15 cards and a section to about 40. Past that, move the detail to a topic board.
- **Cards show their text:** a document card placed without a size is 480 wide and as tall as its text (up to 720), so the board can be read without opening documents one by one, and every card has the same width, so they line up in columns. Keep that size: don't shrink cards to make the layout compact; a tall map is fine, the user zooms. `read_board` marks a card that hides text ("cut:"), and `find_problems` counts them per board: fix them with `update_board_nodes` `fit`. `fit` with `lead` (title and opening only) is for a compact board the user asked for. `scale_on_board` enlarges a frame's cards together and keeps the layout.

## Building or reorganising a section frame

This was tested on a real map: it splits a crowded section frame into subframes.

1. Run `read_board` and `view_board` around the section frame. Group its cards by subtopic using their relations (`list_relations`): what expands or depends on what. Move strays out (a card from another section, an overview document) with `update_board_nodes` and `frame`.
2. For each subtopic, run `frame_on_board` with its cards and a title. The new frame nests inside the section frame by itself.
3. Inside each subframe, run `arrange_by_connections` with `frame`. It orders by the connectors on the board, so on a new map run `draw_relations` first: questions go under their document and linked cards side by side. For a hierarchy, use `arrange_as_tree` from its root instead.
4. Run `arrange_on_board` with just the section frame and `columns: 2` (or 3). That lays out its subframes in a grid, and the frame fits around them. With `order: given`, they go in the order you list (or the frame's member order) rather than where they stand.
5. Run `tidy_board` to settle the other sections. It moves only what overlaps, and it can shift whole frames to make room, so look at `view_board` around the whole map afterwards. Replies to `update_board_nodes` say when a move carried a node into or out of a frame: check those lines.
6. For a new section, place its cards with `place_on_board` and `frame` set to the section frame. They go in rows as wide as the frame, under what it already holds; the reply says where each one landed. Then continue from step 2.

A frame that grows moves aside what lay below it (or to its right) at its level, keeping the gap, so adding to a section doesn't make it overlap the row under it. A card taken off with `remove_from_board` leaves no hole in its frame: the cards after it in its row move left, and an emptied row closes up.

On a big map, `read_board` with `frames_only` gives the outline (every frame and what it holds), `read_board` with `frame` lists one section with its connectors, and `read_board` with `query` (the search syntax: `status:dropped`, `#tag`, words) lists only the matching cards with their node ids and frames. `read_artifact` gives a document's node id on each board it is on.

## Topic boards

Make one in the section folder (`create_artifact` with kind `board`), then put it on the map as a card in its subframe. Common layouts:

- **Comparison**, for a big question:
  ```
           [Question?]
   [Option A]  [Option B]  [Option C]      side by side, same height
   [needs X]   [costs Y]   [example Z]     what each depends on or implies
  ```
  Link the options `alternative-to` each other, and the question's details compare them.
- **Tree**, for an idea and what expands it, a hierarchy or a tech tree. Connect parents to children (relations, or `line: true` for a drawing), then `arrange_as_tree` from the root. Use `direction: down` for an org-chart look and `right` for a mind map.
- **Diagram**, for a process, a loop or a decision: see diagrams.md. Put the cards the diagram is about in a frame beside it.
- **Timeline:** frames left to right, one per era, phase or season, with cards inside in order.
- **Map of a place:** a picture (an imported map or sketch) with cards and stickies placed on it, grouped with it.

## Checks after every layout change

- Run `find_problems`: it lists cards over cards, cut cards, nodes lying on a frame that doesn't hold them, frames touching, and connectors running across a frame. Fix what it reports for this board.
- Run `view_board` for what a list can't judge. Of the whole map, it is an overview (cards as blocks, each section with its counts): are sections balanced, related ones near each other, connectors short? Around a frame or a diagram, it shows the cards: does it read well, do arrows tangle?
- Run `read_board` and check each frame's members. A node moved into a frame's area joins it.
- Fold answered questions (`set_board_options` with `fold_answered`) on boards about the current design. Keep them shown on boards about how decisions were reached.
- When the project has a rule like "dropped ideas stay in the tree, not on the map", set it once with `set_board_options` and `hide` (`status:dropped,parked`) instead of removing cards by hand: cards leave as their documents come to match, and come back to their frame if one is reopened.
