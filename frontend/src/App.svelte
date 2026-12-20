<script>
  import { onMount } from 'svelte';
  import * as api from './lib/notesApi.js';

  /** @type {import('./lib/notesApi.js').Note[]} */
  let notes = $state([]);
  let title = $state('');
  let content = $state('');
  let error = $state('');
  let saving = $state(false);
  /** Message from the last `notes.changed` event pushed by V. */
  let toast = $state('');

  /** @param {unknown} e */
  function message(e) {
    return e instanceof Error ? e.message : String(e);
  }

  /** @param {number} ms */
  function formatDate(ms) {
    return new Date(ms).toLocaleDateString('fr-FR');
  }

  onMount(() => {
    api
      .listNotes()
      .then((list) => (notes = list))
      .catch((e) => (error = `Impossible de charger les notes : ${message(e)}`));

    // V -> JS: the backend announces every change, with the new total.
    /** @type {ReturnType<typeof setTimeout> | undefined} */
    let timer;
    const unsubscribe = api.onNotesChanged((change) => {
      const verb = change.action === 'added' ? 'ajoutée' : 'supprimée';
      toast = `Note ${verb} · ${change.count} au total`;
      clearTimeout(timer);
      timer = setTimeout(() => (toast = ''), 2500);
    });

    return () => {
      unsubscribe();
      clearTimeout(timer);
    };
  });

  /** @param {SubmitEvent} event */
  async function addNote(event) {
    event.preventDefault();
    if (!title.trim() || !content.trim() || saving) return;

    saving = true;
    error = '';
    try {
      const note = await api.addNote(title.trim(), content.trim());
      notes = [note, ...notes];
      title = '';
      content = '';
    } catch (e) {
      error = `Impossible d'ajouter la note : ${message(e)}`;
    } finally {
      saving = false;
    }
  }

  /** @param {number} id */
  async function deleteNote(id) {
    error = '';
    try {
      await api.deleteNote(id);
      notes = notes.filter((note) => note.id !== id);
    } catch (e) {
      error = `Impossible de supprimer la note : ${message(e)}`;
    }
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

        {#if error}
          <p class="error" role="alert">{error}</p>
        {/if}

        <button type="submit" disabled={saving}>+ Ajouter une note</button>
      </form>
    </section>

    <section class="notes-section">
      <div class="section-heading">
        <h3>Mes notes</h3>
        <span>{notes.length} éléments</span>
      </div>

      {#if notes.length === 0}
        <div class="empty">
          <span class="empty-icon">✎</span>
          <h3>Aucune note pour le moment</h3>
          <p>Commence par créer ta première note.</p>
        </div>
      {:else}
        <div class="notes-list">
          {#each notes as note (note.id)}
            <article class="note-card">
              <div class="note-top">
                <h4>{note.title}</h4>
                <button
                  class="delete"
                  type="button"
                  aria-label="Supprimer la note"
                  onclick={() => deleteNote(note.id)}
                >×</button>
              </div>
              <p>{note.content}</p>
              <span class="date">{formatDate(note.created_at)}</span>
            </article>
          {/each}
        </div>
      {/if}
    </section>
  </main>

  {#if toast}
    <div class="toast" role="status">{toast}</div>
  {/if}

  <footer>
    Mini Notes · Développé avec V + Vulpi + Svelte
  </footer>
</div>
