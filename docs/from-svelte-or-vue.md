# Come from Svelte or Vue

<a id="switch-problem"></a>
## Problem

The markup of a `.gleamfc` file looks like Svelte, but the code around it follows a different model. In Svelte and Vue, a component changes its own variables, and the framework updates the page. In Gleam, no value changes. If you translate a component line by line, you look for forms that do not exist.

This guide shows one small app in Svelte, in Vue, and in gleamfc. It then gives the steps to move your own component.

<a id="switch-concepts"></a>
## Concepts

- **Model.** One value that holds the state of the app, for example the tasks and the text in a field.
- **Message.** A value that tells what the user did, for example `Added`. An event handler is a message, not a function that changes something.
- **Update.** The function `update` takes the model and a message, and returns the next model. It is the only place where the state changes.
- **View.** The markup of the file. Lustre calls it with the new model after each message, and changes only the different parts of the page.
- **Effect.** Work outside of these functions, for example a request to a server. `update` returns it, and Lustre does it.

A component is usually only a view. It gets its data as arguments and has no state. The page that uses it has the model.

<a id="switch-mechanism"></a>
## Mechanism

<a id="switch-before"></a>
### The app before

The app is a list of tasks. The user adds a task, marks it as done, and can hide the tasks that are done. A row of the list is a component. Read only the version that you know.

<a id="switch-svelte"></a>
#### The app in Svelte

`App.svelte`:

```svelte
<script>
  import TaskRow from './TaskRow.svelte';

  let tasks = $state([{ id: 1, title: 'Buy bread', done: false }]);
  let draft = $state('');
  let openOnly = $state(false);

  let shown = $derived(openOnly ? tasks.filter((task) => !task.done) : tasks);

  function add(event) {
    event.preventDefault();
    if (draft.trim() === '') return;
    tasks.push({ id: tasks.length + 1, title: draft.trim(), done: false });
    draft = '';
  }
</script>

<form onsubmit={add}>
  <label>New task <input bind:value={draft} /></label>
  <button disabled={draft === ''}>Add</button>
</form>

<label><input type="checkbox" bind:checked={openOnly} /> Only open tasks</label>

{#if shown.length > 0}
  <ul>
    {#each shown as task (task.id)}
      <TaskRow {task} ontoggle={() => (task.done = !task.done)} />
    {/each}
  </ul>
{:else}
  <p class="empty">No tasks.</p>
{/if}

<style>
.empty { color: gray; }
</style>
```

`TaskRow.svelte`:

```svelte
<script>
  let { task, ontoggle } = $props();
</script>

<li class:done={task.done}>
  <label><input type="checkbox" checked={task.done} onchange={ontoggle} /> {task.title}</label>
</li>

<style>
.done { text-decoration: line-through; }
</style>
```

<a id="switch-vue"></a>
#### The app in Vue

`App.vue`:

```vue
<script setup>
import { computed, ref } from 'vue'
import TaskRow from './TaskRow.vue'

const tasks = ref([{ id: 1, title: 'Buy bread', done: false }])
const draft = ref('')
const openOnly = ref(false)

const shown = computed(() =>
  openOnly.value ? tasks.value.filter((task) => !task.done) : tasks.value
)

function add() {
  if (draft.value.trim() === '') return
  tasks.value.push({ id: tasks.value.length + 1, title: draft.value.trim(), done: false })
  draft.value = ''
}
</script>

<template>
  <form @submit.prevent="add">
    <label>New task <input v-model="draft" /></label>
    <button :disabled="draft === ''">Add</button>
  </form>

  <label><input type="checkbox" v-model="openOnly" /> Only open tasks</label>

  <ul v-if="shown.length > 0">
    <TaskRow v-for="task in shown" :key="task.id" :task="task" @toggle="task.done = !task.done" />
  </ul>
  <p v-else class="empty">No tasks.</p>
</template>

<style scoped>
.empty { color: gray; }
</style>
```

`TaskRow.vue`:

```vue
<script setup>
defineProps(['task'])
defineEmits(['toggle'])
</script>

<template>
  <li :class="{ done: task.done }">
    <label><input type="checkbox" :checked="task.done" @change="$emit('toggle')" /> {{ task.title }}</label>
  </li>
</template>

<style scoped>
.done { text-decoration: line-through; }
</style>
```

<a id="switch-after"></a>
### The app in gleamfc

The row is `src/tasks/task_row.gleamfc`. It defines the type `Task`, because it is the smallest part that needs it:

```html
<script args="task: Task, on_check: fn(Bool) -> msg">
pub type Task {
  Task(id: Int, title: String, done: Bool)
}
</script>

<li class:done={task.done}>
  <label><input type="checkbox" checked={task.done} on:check={on_check} /> {task.title}</label>
</li>

<style>
.done { text-decoration: line-through; }
</style>
```

`on_check` is the callback of the row. Its type tells that the row gives a `Bool` to it. The row does not know which message the page makes from it.

The page is `src/tasks/app.gleamfc`:

```html
<script args="model: Model">
import gleam/list
import gleam/string
import tasks/task_row.{type Task, Task}

pub type Model {
  Model(tasks: List(Task), draft: String, open_only: Bool)
}

pub type Msg {
  DraftChanged(String)
  OpenOnlyChanged(Bool)
  Added
  Checked(id: Int, done: Bool)
}

pub fn init(_flags: Nil) -> Model {
  let tasks = [Task(id: 1, title: "Buy bread", done: False)]
  Model(tasks:, draft: "", open_only: False)
}

pub fn update(model: Model, msg: Msg) -> Model {
  case msg {
    DraftChanged(draft) -> Model(..model, draft:)
    OpenOnlyChanged(open_only) -> Model(..model, open_only:)
    Added -> add(model, string.trim(model.draft))
    Checked(id, done) ->
      Model(..model, tasks: list.map(model.tasks, set_done(_, id, done)))
  }
}

fn add(model: Model, title: String) -> Model {
  case title {
    "" -> model
    _ -> {
      let task = Task(id: list.length(model.tasks) + 1, title:, done: False)
      Model(..model, tasks: list.append(model.tasks, [task]), draft: "")
    }
  }
}

fn set_done(task: Task, id: Int, done: Bool) -> Task {
  case task.id == id {
    True -> Task(..task, done:)
    False -> task
  }
}

fn shown(model: Model) -> List(Task) {
  case model.open_only {
    True -> list.filter(model.tasks, fn(task) { !task.done })
    False -> model.tasks
  }
}
</script>

{@let tasks = shown(model)}
<form on:submit={Added}>
  <label>New task <input value={model.draft} on:input={DraftChanged} /></label>
  <button disabled={model.draft == ""}>Add</button>
</form>

<label><input type="checkbox" checked={model.open_only} on:check={OpenOnlyChanged} /> Only open tasks</label>

{#if tasks != []}
  <ul>
    {#each tasks as task (task.id)}
      <task_row.view task={task} on_check={Checked(task.id, _)} />
    {/each}
  </ul>
{:else}
  <p class="empty">No tasks.</p>
{/if}

<style>
.empty { color: gray; }
</style>
```

The main module `src/tasks.gleam` starts the app:

```gleam
import lustre
import tasks/app

pub fn main() -> Nil {
  let app = lustre.simple(app.init, app.update, app.view)
  let assert Ok(_) = lustre.start(app, "#app", Nil)
  Nil
}
```

These parts are different from Svelte and Vue:

1. **The fields have no binding.** `value={model.draft}` shows the text, and `on:input={DraftChanged}` sends the new text to `update`.
2. **A checkbox has the event `on:check`.** It gives `True` or `False`. `on:change` and `on:input` give the text of a field.
3. **The row changes nothing.** `Checked(task.id, _)` is a function that waits for the `Bool` of the checkbox. The page then makes a new list with `list.map`.
4. **The filter is a function.** `shown(model)` calculates the list again for each view. It cannot be out of date. `{@let}` gives a name to the result, and it must be the first item of the markup.
5. **The form needs no `preventDefault`.** `on:submit` always stops the page load.

<a id="switch-steps"></a>
### Move your own component

1. If you have no project, make one with `gleam run -m gleamfc -- init`. See the [quick start](../README.md).
2. Paste the component into a new file with a lowercase name. For `TaskRow.svelte`, the name is `task_row.gleamfc`.
3. Put the cursor on a message in the markup, and select "Correct all ... mistakes from other frameworks in this file". This changes most of the markup. See [Correct code with an action](editors.md#editors-actions).
4. Move the old script to a different file, so that you can read it.
5. Write a new script with `args="model: Model"`. Each `$state` or `ref` of the old script becomes a field of `Model`. Write `init` with the first values.
6. Write `model.` before the other names of the state in the markup.
7. Write a message for each event that has none. For a field, the action already wrote the name, for example `DraftChanged`.
8. Put the cursor on a message, and select "Add all ... missing messages". The action writes `Msg` with the types, and `update` with one branch for each message. See [Add the messages of the markup](editors.md#editors-messages).
9. Write the code for each branch that has `todo`.
10. Write a function for each `$derived` or `computed`.
11. Correct the messages of gleamfc and Gleam that stay.

If the component has no state of its own, omit steps 5, 6, 8, and 9. Write its props and its callbacks in `args`.

The action changes only the markup. It does not translate the script. Thus, you must change these parts:

- The script, because it is JavaScript.
- `bind:value` and `v-model` on a number field, a radio button, a `<select>`, an item of a list, or a prop. There, the message needs more than a new text.
- A handler that is a function, for example `() => save()`, because it must be a message.
- `:class` with an object, for example `{ done: task.done }`. Write `class:done={task.done}`.

Until the script is Gleam, you see only the messages of gleamfc. After that, the Gleam compiler also reports its errors, for example for `===`.

<a id="switch-table"></a>
### What to write

| Svelte | Vue | gleamfc |
| --- | --- | --- |
| `$state` | `ref`, `reactive` | A field of `Model` |
| `$derived` | `computed` | A function of the model |
| `$props` | `defineProps` | `<script args="task: Task">` |
| A default for a prop | `withDefaults` | `<script args="size: Int = 1">` |
| `onclose` as a prop | `$emit('close')` | An argument, for example `on_close: msg` |
| `onclick={save}` | `@click="save"` | `on:click={Saved}` |
| `bind:value={name}` | `v-model="name"` | `value={model.name} on:input={NameChanged}` |
| `bind:checked={done}` | `v-model="done"` on a checkbox | `checked={model.done} on:check={DoneChanged}` |
| `class:done={done}` | `:class="{ done }"` | `class:done={done}` |
| `{#if a}` | `v-if="a"` | `{#if a}<p>A</p>{:else}<p>B</p>{/if}` |
| `{#each items as item (item.id)}` | `v-for` with `:key` | `{#each items as item (item.id)}<p>A</p>{/each}` |
| `{#await request}` | `<Suspense>` | A type with a value for each state, and `{#case}`. See [Larger parts of an app](#switch-more). |
| `{@render children()}` | `<slot />` | The argument `children: List(Element(msg))` and `{@render children}` |
| `{#snippet title()}` | `<template #title>` | `{#slot title}` in the call. See [Slots](spec.md#spec-template-slots). |
| `$effect`, `onMount` | `watch`, `onMounted` | An effect that `update` or `init` returns |
| `bind:this` for the focus | `ref` for the focus | The effect `document.focus`. See [Effects for the document](spec.md#spec-document). |
| A store | Pinia | The model of the app |
| `setContext` | `provide` | An argument |
| `<style>` | `<style scoped>` | `<style>`, which is always scoped |

<a id="switch-more"></a>
### Larger parts of an app

- **State in a component.** In Svelte and Vue, each component can have its own state. Here, start with one model for the app. If a component must keep state that no other part needs, see [Components with local state](spec.md#spec-stateful).
- **Pages.** Lustre has no file-based router. See [Pages with an address](migrate.md#migrate-router), or start with `init --router`.
- **Data.** A tutorial shows how to [5. Load data from a server](pages.md#pages-data) and how to [6. Send a form to a server](pages.md#pages-form).
- **Pages from a server.** One component can work in the browser, on a server, and in static files. See [the guide to the rendering modes](rendering-modes.md).
- **A Svelte or Vue component that must stay.** Make it a custom element, and use it as a tag. See [Web components from a different library](migrate.md#migrate-web-components).

<a id="switch-proof"></a>
## Proof

We built the three versions of this app with Svelte 5, Vue 3, and Lustre 5. A program did the same steps in each one in a real browser. It added tasks with the button and with Enter, tried an empty text, marked tasks, and used the filter. After each step, the tasks, the fields, the button, and the visible styles were the same.

The check of the project compiles the gleamfc version and the forms in the table. Tests also paste the markup of the two old versions and make sure that the action gives the result that this guide describes.
