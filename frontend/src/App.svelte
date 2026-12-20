<script>
  import { onMount, tick } from 'svelte';
  import * as api from './lib/notesApi.js';

  /** @typedef {import('./lib/notesApi.js').Note} Note */

  /** @type {Note[]} */
  let notes = $state([]);
  let title = $state('');
  let content = $state('');
  let tagsText = $state('');
  let error = $state('');
  let saving = $state(false);

  let query = $state('');
  let sortOrder = $state(api.loadSortOrder());
  let tags = $derived(api.allTags(notes));
  /** Tag chosen to filter the list, or ''. */
  let activeTag = $state('');
  let filtered = $derived(query.trim() !== '' || activeTag !== '');
  let visible = $derived(
    api.sortNotes(api.searchNotes(api.filterByTag(notes, activeTag), query), sortOrder),
  );
  let pinnedCount = $derived(visible.filter((n) => n.pinned).length);

  /** Id of the note being edited, or null. */
  let editingId = $state(/** @type {number | null} */ (null));
  let editTitle = $state('');
  let editContent = $state('');
  let editTags = $state('');
  let editError = $state('');
  let editSaving = $state(false);

  /**
   * Message from the last `notes.changed` event pushed by V. After a
   * deletion it carries the deleted note, so that it can be put back.
   * @type {{ text: string, undo?: Note } | null}
   */
  let toast = $state(null);
  /** @type {ReturnType<typeof setTimeout> | undefined} */
  let toastTimer;
  let exporting = $state(false);
  let exportError = $state('');

  /** Notes being deleted, by id, until their `deleted` event arrives. */
  const deleting = new Map();

  const verbs = {
    added: 'ajoutée',
    updated: 'modifiée',
    deleted: 'supprimée',
    restored: 'restaurée',
    pinned: 'épinglée',
    unpinned: 'désépinglée',
  };

  /** @param {unknown} e */
  function message(e) {
    return e instanceof Error ? e.message : String(e);
  }

  /** @param {number} ms */
  function formatDate(ms) {
    return new Date(ms).toLocaleDateString('fr-FR');
  }

  /**
   * @param {string} text
   * @param {Note} [undo]
   */
  function showToast(text, undo) {
    toast = { text, undo };
    clearTimeout(toastTimer);
    // Leave time to reach the "Annuler" button.
    toastTimer = setTimeout(() => (toast = null), undo ? 6000 : 2500);
  }

  onMount(() => {
    api
      .listNotes()
      .then((list) => (notes = list))
      .catch((e) => (error = `Impossible de charger les notes : ${message(e)}`));

    // V -> JS: the backend announces every change, with the new total.
    const unsubscribe = api.onNotesChanged((change) => {
      const undo = change.action === 'deleted' ? deleting.get(change.id) : undefined;
      deleting.delete(change.id);
      showToast(`Note ${verbs[change.action]} · ${change.count} au total`, undo);
    });

    return () => {
      unsubscribe();
      clearTimeout(toastTimer);
    };
  });

  /** @param {SubmitEvent} event */
  async function addNote(event) {
    event.preventDefault();
    if (!title.trim() || !content.trim() || saving) return;

    saving = true;
    error = '';
    try {
      const note = await api.addNote(title.trim(), content.trim(), api.parseTags(tagsText));
      notes = [note, ...notes];
      title = '';
      content = '';
      tagsText = '';
    } catch (e) {
      error = `Impossible d'ajouter la note : ${message(e)}`;
    } finally {
      saving = false;
    }
  }

  /** @param {Note} note */
  async function deleteNote(note) {
    error = '';
    // Before invoking: the `deleted` event may arrive before the reply.
    deleting.set(note.id, note);
    try {
      await api.deleteNote(note.id);
      notes = notes.filter((n) => n.id !== note.id);
      if (editingId === note.id) editingId = null;
      dropStaleTag();
    } catch (e) {
      deleting.delete(note.id);
      error = `Impossible de supprimer la note : ${message(e)}`;
    }
  }

  async function undoDelete() {
    const note = toast?.undo;
    if (!note) return;
    toast = null;
    clearTimeout(toastTimer);
    error = '';
    try {
      const restored = await api.restoreNote(note);
      notes = api.insertNewestFirst(notes, restored);
    } catch (e) {
      error = `Impossible de restaurer la note : ${message(e)}`;
    }
  }

  /** @param {Note} note */
  async function togglePin(note) {
    error = '';
    try {
      const updated = await api.pinNote(note.id, !note.pinned);
      notes = notes.map((n) => (n.id === note.id ? updated : n));
    } catch (e) {
      error = `Impossible d'épingler la note : ${message(e)}`;
    }
  }

  /** @param {Event & { currentTarget: HTMLSelectElement }} event */
  function changeSort(event) {
    sortOrder = /** @type {import('./lib/notesApi.js').SortOrder} */ (event.currentTarget.value);
    api.saveSortOrder(sortOrder);
  }

  /** @param {string} tag */
  function selectTag(tag) {
    activeTag = activeTag.toLowerCase() === tag.toLowerCase() ? '' : tag;
  }

  /**
   * Clears the tag filter once no note carries the tag any more (after a
   * deletion or an edit), so that it does not come back by surprise if the
   * note is restored.
   */
  function dropStaleTag() {
    if (activeTag && api.filterByTag(notes, activeTag).length === 0) activeTag = '';
  }

  /** @param {import('./lib/notesApi.js').ExportFormat} format */
  async function exportNotes(format) {
    if (exporting) return;
    exporting = true;
    exportError = '';
    try {
      const result = await api.exportNotes(format);
      // On mobile the share sheet is now open: nothing more to say.
      if (!result.shared) showToast(`Notes exportées dans ${result.path}`);
    } catch (e) {
      exportError = `Impossible d'exporter les notes : ${message(e)}`;
    } finally {
      exporting = false;
    }
  }

  /** @param {Note} note */
  async function startEdit(note) {
    editingId = note.id;
    editTitle = note.title;
    editContent = note.content;
    editTags = note.tags.join(', ');
    editError = '';
    await tick();
    document.getElementById(`edit-title-${note.id}`)?.focus();
  }

  function cancelEdit() {
    editingId = null;
    editError = '';
  }

  /** @param {SubmitEvent} event */
  async function saveEdit(event) {
    event.preventDefault();
    const id = editingId;
    if (id === null || !editTitle.trim() || !editContent.trim() || editSaving) return;

    editSaving = true;
    editError = '';
    try {
      const updated = await api.updateNote(
        id,
        editTitle.trim(),
        editContent.trim(),
        api.parseTags(editTags),
      );
      notes = notes.map((n) => (n.id === id ? updated : n));
      editingId = null;
      dropStaleTag();
    } catch (e) {
      editError = `Impossible de modifier la note : ${message(e)}`;
    } finally {
      editSaving = false;
    }
  }

  /** @param {KeyboardEvent} event */
  function editKeydown(event) {
    if (event.key === 'Escape') cancelEdit();
  }
</script>

<svelte:head>
  <title>Mini Notes</title>
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <meta name="theme-color" content="#101827" />
</svelte:head>

<div class="app">
  <header class="header">
    <div class="brand">
      <div class="logo">N</div>
      <div>
        <h1>Mini Notes</h1>
        <p>Ton espace personnel</p>
      </div>
    </div>
    <span class="note-count">{notes.length} notes</span>
  </header>

  <main>
    <section class="welcome">
      <p class="eyebrow">MON ESPACE</p>
      <h2>Capture tes idées.</h2>
      <p>Garde tes pensées et tes idées au même endroit.</p>
    </section>

    <section class="editor">
      <h3>Nouvelle note</h3>

      <form onsubmit={addNote}>
        <input
          bind:value={title}
          placeholder="Titre de la note"
          maxlength="80"
          required
        />

        <textarea
          bind:value={content}
          placeholder="Qu'as-tu en tête ?"
          rows="4"
          required
        ></textarea>

        <input
          bind:value={tagsText}
          placeholder="Étiquettes, séparées par des virgules"
          aria-label="Étiquettes"
        />

        {#if error}
          <p class="error" role="alert">{error}</p>
        {/if}

        <button type="submit" disabled={saving}>+ Ajouter une note</button>
      </form>
    </section>

    <section class="notes-section">
      <div class="section-heading">
        <h3>Mes notes</h3>
        <span>
          {filtered ? `${visible.length} / ${notes.length}` : notes.length} éléments
        </span>
      </div>

      {#if notes.length > 0}
        <div class="list-tools">
          <input
            class="search"
            type="search"
            bind:value={query}
            placeholder="Rechercher…"
            aria-label="Rechercher dans les notes"
          />
          <select class="sort" value={sortOrder} onchange={changeSort} aria-label="Trier les notes">
            {#each api.SORT_ORDERS as [value, label] (value)}
              <option {value}>{label}</option>
            {/each}
          </select>
        </div>
      {/if}

      {#if tags.length > 0}
        <div class="tag-bar" role="group" aria-label="Filtrer par étiquette">
          {#each tags as { tag, count } (tag)}
            <button
              type="button"
              class="tag"
              aria-pressed={activeTag.toLowerCase() === tag.toLowerCase()}
              onclick={() => selectTag(tag)}
            >#{tag} <span class="tag-count">{count}</span></button>
          {/each}
        </div>
      {/if}

      {#if notes.length === 0}
        <div class="empty">
          <span class="empty-icon">✎</span>
          <h3>Aucune note pour le moment</h3>
          <p>Commence par créer ta première note.</p>
        </div>
      {:else if visible.length === 0}
        <div class="empty">
          <span class="empty-icon">⌕</span>
          <h3>Aucun résultat</h3>
          <p>
            Aucune note ne contient « {query.trim()} »{#if activeTag}
              avec l'étiquette #{activeTag}{/if}.
          </p>
        </div>
      {:else}
        <div class="notes-list">
          {#each visible as note, i (note.id)}
            {#if pinnedCount > 0 && (i === 0 || i === pinnedCount)}
              <p class="group-label">{i === 0 ? 'Épinglées' : 'Autres notes'}</p>
            {/if}
            <article class="note-card" class:pinned={note.pinned}>
              {#if editingId === note.id}
                <form class="edit-form" onsubmit={saveEdit}>
                  <input
                    id="edit-title-{note.id}"
                    bind:value={editTitle}
                    aria-label="Titre"
                    maxlength="80"
                    required
                    onkeydown={editKeydown}
                  />
                  <textarea
                    bind:value={editContent}
                    aria-label="Contenu"
                    rows="4"
                    required
                    onkeydown={editKeydown}
                  ></textarea>
                  <input
                    bind:value={editTags}
                    placeholder="Étiquettes, séparées par des virgules"
                    aria-label="Étiquettes"
                    onkeydown={editKeydown}
                  />

                  {#if editError}
                    <p class="error" role="alert">{editError}</p>
                  {/if}

                  <div class="edit-actions">
                    <button type="button" class="secondary" onclick={cancelEdit}>Annuler</button>
                    <button type="submit" disabled={editSaving}>Enregistrer</button>
                  </div>
                </form>
              {:else}
                <div class="note-top">
                  <h4>{note.title}</h4>
                  <div class="note-actions">
                    <button
                      class="icon pin"
                      type="button"
                      aria-label={note.pinned ? 'Désépingler la note' : 'Épingler la note'}
                      aria-pressed={note.pinned}
                      onclick={() => togglePin(note)}
                    >
                      <svg viewBox="0 0 24 24" width="16" height="16" aria-hidden="true">
                        <path
                          d="M9 3h6l-1 6 4 4v2h-5v6l-1 1-1-1v-6H6v-2l4-4z"
                          fill={note.pinned ? 'currentColor' : 'none'}
                          stroke="currentColor"
                          stroke-width="1.8"
                          stroke-linejoin="round"
                        />
                      </svg>
                    </button>
                    <button
                      class="icon edit"
                      type="button"
                      aria-label="Modifier la note"
                      onclick={() => startEdit(note)}
                    >✎</button>
                    <button
                      class="icon delete"
                      type="button"
                      aria-label="Supprimer la note"
                      onclick={() => deleteNote(note)}
                    >×</button>
                  </div>
                </div>
                <p>{note.content}</p>
                {#if note.tags.length > 0}
                  <div class="tags">
                    {#each note.tags as tag (tag)}
                      <button
                        type="button"
                        class="tag"
                        aria-pressed={activeTag.toLowerCase() === tag.toLowerCase()}
                        onclick={() => selectTag(tag)}
                      >#{tag}</button>
                    {/each}
                  </div>
                {/if}
                <span class="date">
                  {formatDate(note.created_at)}
                  {#if note.updated_at}· modifiée le {formatDate(note.updated_at)}{/if}
                </span>
              {/if}
            </article>
          {/each}
        </div>
      {/if}
    </section>

    {#if notes.length > 0}
      <section class="export">
        <h3>Exporter mes notes</h3>
        <p>
          {api.isNative && /Android|iPhone|iPad/.test(navigator.userAgent)
            ? 'Le fichier s\'ouvre dans le menu de partage : Drive, e-mail, messagerie…'
            : 'Le fichier est enregistré dans ton dossier de téléchargements.'}
        </p>
        <div class="export-actions">
          <button type="button" disabled={exporting} onclick={() => exportNotes('json')}>
            Sauvegarde (JSON)
          </button>
          <button type="button" disabled={exporting} onclick={() => exportNotes('markdown')}>
            Texte (Markdown)
          </button>
        </div>
        {#if exportError}
          <p class="error" role="alert">{exportError}</p>
        {/if}
      </section>
    {/if}
  </main>

  {#if toast}
    <div class="toast" role="status">
      <span>{toast.text}</span>
      {#if toast.undo}
        <button type="button" onclick={undoDelete}>Annuler</button>
      {/if}
    </div>
  {/if}

  <footer>
    Mini Notes · Développé avec V + Vulpi + Svelte
  </footer>
</div>
