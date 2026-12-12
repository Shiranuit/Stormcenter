# Planning: milestones, priorities, trackers

Tracking works best in **tied columns**: a column shows every document carrying a value and fills itself. Answering a question or deciding an idea moves its card, so nobody updates the boards by hand. Read `guide planning` and `guide kanbans` for the tool details.

## Setting up (once, after the user agrees)

1. **Milestones.** Look for an existing field first: a phase, a release or a build-plan step (`list_templates`) is the milestone field, so don't add a second. When the milestones exist only in a document (a plan listing its phases), define the field from that document's own phases, and set each document's value from what the plan links or names. Otherwise ask the user for the milestones and run:
   ```
   define_template key: idea, fields: {milestone: {kind: choice, on_cards: true,
     options: [{value: m1-prototype, description: "The core loop, end to end"}, {value: m2-slice, description: ...}]}}
   define_template key: question, fields: {milestone: {}}      (the same field, with its options)
   ```
2. **Priority:**
   ```
   define_template key: idea, fields: {priority: {kind: choice, on_cards: true,
     options: [{value: now, description: "Being worked on, or blocking"}, {value: next, ...}, {value: later, ...}]}}
   define_template key: question, fields: {priority: {}}
   ```
3. **Tasks** only if the project needs work items that are neither ideas nor questions ("Draw the first wireframes"): `define_template` task, with a `status` field of todo, doing, done and dropped, and the priority and milestone fields.
4. **A tracker per section**, in the section folder:
   ```
   create_artifact kind: kanban, title: "<Section>: tracker", parent: <section>, template: empty,
     scope: {folder: <section>},
     columns: ["Open questions #status:open", "Leaning #status:leaning", "Proposals #status:proposal",
               "Favoured #status:favoured", "Decided #status:decided"]
   ```
   The same columns serve every section: only the title, parent and scope change.
   With tasks, add `"To do #status:todo", "Doing #status:doing", "Done #status:done"`.
5. **Project Kanbans** at the root, each scoped to the root folder:
   - Roadmap: `["M1 #milestone:m1-prototype", "M2 #milestone:m2-slice", ...]`, one column per milestone value.
   - Priorities: `["Now #priority:now", "Next #priority:next", "Later #priority:later"]`.
   - Questions: scope type question, columns by status. Many projects have it already.
6. **On the map:** each tracker goes as a card in its section's frame, and the Roadmap goes in the Start here frame. The user can open them in place. A tracker with all its cards is tall; at map scale, place it with `counts: true` and `fill: true` (`place_on_board` with `frame`): one tile per column with its count, as wide as the frame, readable zoomed out.
7. **Views** (`set_kanban_view`) look at the same cards another way without new Kanbans: grouped by a field (`group: priority`), filtered (`filter: "type:question status:open"`), sorted, as a table or a list. Each is a tab in the app, and a card on a board shows the one named in `kanban_view`. A section tracker might keep its status columns and add "By milestone" (`group: milestone`); a Kanban card showing only "Now" and "In progress" is a view with the other columns in `hidden`.

## What a section tracker shows

```
# Billing: tracker
## Open questions (tied to status:open)
  - Do guests count as seats?                                priority now
## Leaning
  - Which pricing model do we launch with?
## Proposals
  - Annual plans at two months free                          priority now
  - Usage-based pricing for storage
## Favoured
  - A free plan for teams of three                           priority next, milestone m2-slice
## Decided
  - Pricing per seat, billed monthly                         milestone m1-prototype
```

Read it left to right: what is undecided, what is leaning, what is settled. Within a column, the order is the priority: use `place_on_kanban` with `position: 0` for the most pressing.

## Priorities in practice

- Give **now** to three to five items per section at most: what blocks other work, or what the user is about to discuss. Everything else is next or later.
- A blocking question is `now` and sits first in its column.
- Give a milestone only when the work is truly planned for it. Leave everything else without one; the Roadmap then shows what each milestone really holds.

## A review, when the user asks where things stand

1. `read_kanban` on Priorities: what is in Now, and what has finished (answered or decided) and can leave it?
2. For each section tracker: open questions without a priority, proposals waiting for a comparison question, and favoured ideas ready for the user's decision.
3. `read_kanban` on the Roadmap: what does the next milestone still hold that is open?
4. Report, as `[[id|Title]]` links:
   - what moved
   - what is in Now
   - the three to five questions the user should answer next
   - any milestone at risk

   Change priorities only after the user agrees.
