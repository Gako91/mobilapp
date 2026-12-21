<script>
  import { onMount, tick } from 'svelte';
  import { flip } from 'svelte/animate';
  import { fly, scale } from 'svelte/transition';
  import { cubicOut } from 'svelte/easing';
  import * as api from './lib/notesApi.js';
  import Icon from './lib/Icon.svelte';
  import Converter from './lib/Converter.svelte';

  /** @typedef {import('./lib/notesApi.js').Note} Note */

  /** Tab on screen. Notes state lives here, so it survives a change of tab. */
  let view = $state(/** @type {'notes' | 'converter'} */ ('notes'));

  /** @param {'notes' | 'converter'} next */
  function showView(next) {
    if (view === next) return;
    view = next;
    window.scrollTo(0, 0);
  }

  /** The on-screen keyboard covers the page: only the visual viewport shrinks. */
  let keyboardOpen = $state(false);

  onMount(() => {
    const viewport = window.visualViewport;
    if (!viewport) return;
    const update = () => (keyboardOpen = window.innerHeight - viewport.height > 150);
    viewport.addEventListener('resize', update);
    return () => viewport.removeEventListener('resize', update);
  });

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
  let pinnedNotes = $derived(visible.filter((n) => n.pinned));
  let otherNotes = $derived(visible.filter((n) => !n.pinned));

  /** The composer shows its fields once focused or filled. */
  let composerFocused = $state(false);
  let composerOpen = $derived(
    composerFocused || title !== '' || content !== '' || tagsText !== '' || error !== '',
  );

  // Motion: cards glide to their new place; none if the user asks for less.
  const reduceMotion =
    typeof matchMedia === 'function' && matchMedia('(prefers-reduced-motion: reduce)').matches;
  const motion = (/** @type {number} */ ms) => (reduceMotion ? 0 : ms);

  const now = new Date();
  const hour = now.getHours();
  const greeting =
    hour < 5 ? 'Bonne nuit' : hour < 12 ? 'Bonjour' : hour < 18 ? 'Bon après-midi' : 'Bonsoir';
  const today = now.toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long' });

  /** Card color: the hue of its first tag, else the app's violet. */
  const noteHue = (/** @type {Note} */ note) => (note.tags.length ? api.tagHue(note.tags[0]) : 255);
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
      composerFocused = false;
      /** @type {HTMLElement | null} */ (document.activeElement)?.blur();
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

  function closeComposer() {
    title = '';
    content = '';
    tagsText = '';
    error = '';
    composerFocused = false;
    /** @type {HTMLElement | null} */ (document.activeElement)?.blur();
  }

  /** @param {FocusEvent & { currentTarget: HTMLElement }} event */
  function composerFocusOut(event) {
    // Still open while focus moves between the composer's own fields.
    if (!event.currentTarget.contains(/** @type {Node | null} */ (event.relatedTarget))) {
      composerFocused = false;
    }
  }
</script>

<svelte:head>
  <title>Mini Notes</title>
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <meta name="theme-color" content="#101827" />
</svelte:head>

<div class="aurora" aria-hidden="true">
  <span></span><span></span><span></span>
</div>

<div class={['app', { 'keyboard-open': keyboardOpen }]}>
  <header class="header">
    <div class="brand">
      <div class="logo" aria-hidden="true"><Icon name="note" size={20} /></div>
      <div>
        <h1>Mini Notes</h1>
        <p>Ton espace personnel</p>
      </div>
    </div>
  </header>

  <main>
    {#if view === 'converter'}
      <Converter />
    {:else}
    <section class="welcome">
      <p class="eyebrow">{greeting} · {today}</p>
      <h2>Capture tes <span class="gradient-text">idées.</span></h2>
      {#if notes.length > 0}
        <div class="stats">
          <span><strong>{notes.length}</strong> notes</span>
          <span><strong>{notes.filter((n) => n.pinned).length}</strong> épinglées</span>
          <span><strong>{tags.length}</strong> étiquettes</span>
        </div>
      {:else}
        <p>Garde tes pensées et tes idées au même endroit.</p>
      {/if}
    </section>

    <section
      class={['editor', { open: composerOpen }]}
      onfocusin={() => (composerFocused = true)}
      onfocusout={composerFocusOut}
    >
      <form onsubmit={addNote}>
        <div class="composer-head">
          <span class="composer-icon" aria-hidden="true"><Icon name="plus" size={18} /></span>
          <input
            class="composer-title"
            bind:value={title}
            placeholder="Nouvelle note…"
            aria-label="Titre de la note"
            maxlength="80"
            required
          />
        </div>

        <div class="composer-body" inert={!composerOpen}>
          <div class="composer-fields">
            <textarea
              bind:value={content}
              placeholder="Qu'as-tu en tête ?"
              aria-label="Contenu de la note"
              rows="4"
              required
            ></textarea>

            <div class="field-with-icon">
              <Icon name="tag" size={16} />
              <input
                bind:value={tagsText}
                placeholder="Étiquettes, séparées par des virgules"
                aria-label="Étiquettes"
              />
            </div>

            {#if error}
              <p class="error" role="alert">{error}</p>
            {/if}

            <div class="composer-actions">
              <button type="button" class="ghost" onclick={closeComposer}>Fermer</button>
              <button type="submit" class="primary" disabled={saving}>
                <Icon name="plus" size={16} /> Ajouter
              </button>
            </div>
          </div>
        </div>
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
          <div class="field-with-icon search-field">
            <Icon name="search" size={16} />
            <input
              class="search"
              type="search"
              bind:value={query}
              placeholder="Rechercher…"
              aria-label="Rechercher dans les notes"
            />
          </div>
          <div class="select-wrap">
            <select class="sort" value={sortOrder} onchange={changeSort} aria-label="Trier les notes">
              {#each api.SORT_ORDERS as [value, label] (value)}
                <option {value}>{label}</option>
              {/each}
            </select>
            <Icon name="chevron" size={14} />
          </div>
        </div>
      {/if}

      {#if tags.length > 0}
        <div class="tag-bar" role="group" aria-label="Filtrer par étiquette">
          {#each tags as { tag, count } (tag)}
            <button
              type="button"
              class="tag"
              style="--hue: {api.tagHue(tag)}"
              aria-pressed={activeTag.toLowerCase() === tag.toLowerCase()}
              onclick={() => selectTag(tag)}
            >#{tag} <span class="tag-count">{count}</span></button>
          {/each}
        </div>
      {/if}

      {#if notes.length === 0}
        <div class="empty" in:fly={{ y: 12, duration: motion(300) }}>
          <div class="empty-art" aria-hidden="true">
            <span class="empty-icon"><Icon name="note" size={30} /></span>
          </div>
          <h3>Aucune note pour le moment</h3>
          <p>Commence par créer ta première note.</p>
        </div>
      {:else if visible.length === 0}
        <div class="empty">
          <div class="empty-art" aria-hidden="true">
            <span class="empty-icon"><Icon name="search" size={28} /></span>
          </div>
          <h3>Aucun résultat</h3>
          <p>
            Aucune note ne contient « {query.trim()} »{#if activeTag}
              avec l'étiquette #{activeTag}{/if}.
          </p>
        </div>
      {:else}
        {#if pinnedNotes.length > 0}
          <p class="group-label"><Icon name="pin" size={12} filled />Épinglées</p>
          <div class="notes-list">
            {#each pinnedNotes as note, i (note.id)}
              <article
                class="note-card pinned"
                style="--hue: {noteHue(note)}"
                animate:flip={{ duration: motion(320), easing: cubicOut }}
                in:fly={{ y: 16, duration: motion(320), delay: motion(Math.min(i, 8) * 35) }}
              >
                {@render cardBody(note)}
              </article>
            {/each}
          </div>
          {#if otherNotes.length > 0}
            <p class="group-label">Autres notes</p>
          {/if}
        {/if}
        <div class="notes-list">
          {#each otherNotes as note, i (note.id)}
            <article
              class="note-card"
              style="--hue: {noteHue(note)}"
              animate:flip={{ duration: motion(320), easing: cubicOut }}
              in:fly={{ y: 16, duration: motion(320), delay: motion(Math.min(i, 8) * 35) }}
            >
              {@render cardBody(note)}
            </article>
          {/each}
        </div>
      {/if}
    </section>

    {#if notes.length > 0}
      <section class="export">
        <div class="export-head">
          <span class="export-icon" aria-hidden="true"><Icon name="share" size={18} /></span>
          <div>
            <h3>Exporter mes notes</h3>
            <p>
              {api.isNative && /Android|iPhone|iPad/.test(navigator.userAgent)
                ? 'Le fichier s\'ouvre dans le menu de partage : Drive, e-mail, messagerie…'
                : 'Le fichier est enregistré dans ton dossier de téléchargements.'}
            </p>
          </div>
        </div>
        <div class="export-actions">
          <button type="button" disabled={exporting} onclick={() => exportNotes('json')}>
            <Icon name="archive" size={20} />
            <span><strong>Sauvegarde</strong><small>JSON complet</small></span>
          </button>
          <button type="button" disabled={exporting} onclick={() => exportNotes('markdown')}>
            <Icon name="text" size={20} />
            <span><strong>Texte</strong><small>Markdown lisible</small></span>
          </button>
        </div>
        {#if exportError}
          <p class="error" role="alert">{exportError}</p>
        {/if}
      </section>
    {/if}
    {/if}
  </main>

  {#if toast}
    <div class="toast" role="status" transition:fly={{ y: 24, duration: motion(220) }}>
      <span>{toast.text}</span>
      {#if toast.undo}
        <button type="button" onclick={undoDelete}>Annuler</button>
      {/if}
    </div>
  {/if}

  <nav class="dock" aria-label="Navigation principale">
    <button
      type="button"
      aria-current={view === 'notes' ? 'page' : undefined}
      onclick={() => showView('notes')}
    ><Icon name="note" size={20} />Notes</button>
    <button
      type="button"
      aria-current={view === 'converter' ? 'page' : undefined}
      onclick={() => showView('converter')}
    ><Icon name="coins" size={20} />Devises</button>
  </nav>

  <footer>
    Mini Notes · Développé avec V + Vulpi + Svelte
  </footer>
</div>

{#snippet cardBody(/** @type {Note} */ note)}
  {#if editingId === note.id}
    <form class="edit-form" onsubmit={saveEdit} in:scale={{ start: 0.98, duration: motion(160) }}>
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
      <div class="field-with-icon">
        <Icon name="tag" size={16} />
        <input
          bind:value={editTags}
          placeholder="Étiquettes, séparées par des virgules"
          aria-label="Étiquettes"
          onkeydown={editKeydown}
        />
      </div>

      {#if editError}
        <p class="error" role="alert">{editError}</p>
      {/if}

      <div class="edit-actions">
        <button type="button" class="secondary ghost" onclick={cancelEdit}>Annuler</button>
        <button type="submit" class="primary" disabled={editSaving}>Enregistrer</button>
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
        ><Icon name="pin" size={16} filled={note.pinned} /></button>
        <button
          class="icon edit"
          type="button"
          aria-label="Modifier la note"
          onclick={() => startEdit(note)}
        ><Icon name="edit" size={16} /></button>
        <button
          class="icon delete"
          type="button"
          aria-label="Supprimer la note"
          onclick={() => deleteNote(note)}
        ><Icon name="trash" size={16} /></button>
      </div>
    </div>
    <p>{note.content}</p>
    {#if note.tags.length > 0}
      <div class="tags">
        {#each note.tags as tag (tag)}
          <button
            type="button"
            class="tag"
            style="--hue: {api.tagHue(tag)}"
            aria-pressed={activeTag.toLowerCase() === tag.toLowerCase()}
            onclick={() => selectTag(tag)}
          >#{tag}</button>
        {/each}
      </div>
    {/if}
    <span class="date">
      <Icon name="clock" size={12} />
      {formatDate(note.created_at)}
      {#if note.updated_at}· modifiée le {formatDate(note.updated_at)}{/if}
    </span>
  {/if}
{/snippet}
