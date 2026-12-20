
<script>
  let notes = [
    {
      id: 1,
      title: 'Bienvenue dans Mini Notes',
      content: 'Ma première application Android avec V, Vulpi et Svelte.',
      date: new Date().toLocaleDateString('fr-FR')
    },
    {
      id: 2,
      title: 'Architecture du projet',
      content: 'Frontend Svelte, backend V et runtime Vulpi.',
      date: new Date().toLocaleDateString('fr-FR')
    }
  ];

  let title = '';
  let content = '';

  function addNote(event) {
    event.preventDefault();

    if (!title.trim() || !content.trim()) return;

    notes = [
      {
        id: Date.now(),
        title: title.trim(),
        content: content.trim(),
        date: new Date().toLocaleDateString('fr-FR')
      },
      ...notes
    ];

    title = '';
    content = '';
  }

  function deleteNote(id) {
    notes = notes.filter(note => note.id !== id);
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

        <button type="submit">+ Ajouter une note</button>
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
              <span class="date">{note.date}</span>
            </article>
          {/each}
        </div>
      {/if}
    </section>
  </main>

  <footer>
    Mini Notes · Développé avec V + Vulpi + Svelte
  </footer>
</div>
