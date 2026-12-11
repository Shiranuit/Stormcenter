# Diagrams and pictures

Draw whenever a structure is easier to see than to read: a game loop, a process, a decision tree, a state machine, how systems feed each other, a hierarchy or a timeline. Drawn parts (shapes, text, lines) stand for nothing in the graph. Cards and their connectors are the documents and their relations. A good diagram mixes both: the drawing explains, and the cards it points at hold the design. Read `guide diagrams` for the tool details.

## Mermaid first

`draw_mermaid` draws a flowchart: shapes, labelled arrows, and a frame per subgraph, laid out. It can make a new board, whose notes keep the source, or draw on an existing board at `x`, `y`.

```
graph TD
  subgraph Spread
    seal([A seal breaks]) --> front[The corruption front advances one realm step]
    front --> near{Sanctity nearby?}
    near -- yes --> stall[The front stalls at the border]
    near -- no --> turn[The land turns corrupt]
    turn -- next year --> front
  end
```

Use `([...])` for a start or event (an oval), `[...]` for a step, `{...}` for a decision and `{{...}}` for a system or resource (a hexagon). Use `graph LR` for a left-to-right flow.

## By hand

**Shapes**, one meaning each:

| Shape | For |
|---|---|
| ellipse | start, end, event |
| rect | step, thing |
| diamond (`shape: "diamond"`) | decision |
| polygon, 6 sides | system, resource |
| triangle | warning, direction |

**Size shapes for their words.** At the default font size (15), a character takes about 8 units and a line about 20. A 200x100 rect holds three lines of some 22 characters. Diamonds and ellipses need half as much again. Keep labels to a step, not a sentence.

**Arrows:**
- Use `connect_on_board` with `line: true` and `heads: "end"`. Give every branch of a decision a label ("yes", "no").
- An end can be a free `[x, y]` point, to point at an area.
- `update_board_edges` bends an arrow round cards with one or two `points`, or makes it `straight`.

**Meaning in style:**
- `dash: "dashed"` for optional or uncertain, `"dotted"` for planned.
- A fill colour per kind of step, and `color: "none"` for an outline.
- One legend per board: a small frame holding a sample of each style with a text beside it.

**Groups and frames:**
- Give a shape and its labels the same `group` (`place_on_board` or `update_board_nodes`; for lines, `update_board_edges`), so they move and scale together.
- Put each part of the diagram in a frame, and frames within frames for parts of parts.
- A rectangle drawn around things becomes a frame with `update_board_nodes` and `to_frame: true`.

**Trees:** draw the nodes and lines anywhere, then run `arrange_as_tree` from the root.

**Reuse:** `copy_on_board` copies a diagram or a legend, with its lines, to another board.

## Diagrams and documents together

- Put the documents the diagram is about in a frame beside it, with a line from each step to the card that designs it.
- When a line between two cards does stand for a relation, run `update_board_edges` with `relation_type` to turn it into one. `drawing: true` turns a connector back into a drawing.

## Pictures

Pictures make a board readable at a glance:
- mood and reference pictures beside the biome, culture or place they set
- sketches, maps and screenshots beside the mechanic they show
- a chart from data (a curve, a distribution) beside the balancing question it informs
- an SVG drawing for what shapes and arrows can't show well: a map sketch, a curve, a cross-section of the depth stack

To add one:
1. Run `import_file` with a local file (png, jpg, gif, webp, bmp or svg), or with `svg` and the SVG source text to make a drawing directly. An SVG is sharp at any size. Give it a `viewBox`, and keep its text short and large enough to read on a card.
2. Run `update_artifact` and write in its body what it shows and why it is there. That text is how it is found and reasoned about.
3. Place it in the frame of what it illustrates, sized to its proportions (`w`, `h`), with a short text caption in the same group.
4. Look before describing: `read_artifact` returns the picture (an SVG as its source), and `view_board` draws the pictures on the board (an SVG only as a labelled card: the app draws it, the snapshot can't).

## Check

Run `view_board` after drawing, with `around` set to the diagram's frames: the picture keeps one text size at every scale, so a whole-board view cuts long text short (it ends in "...") even where the app shows it whole. Close up, look for text that still doesn't fit its shape, arrows crossing, frames overlapping, and nodes that joined the wrong frame. Fix them before reporting.
