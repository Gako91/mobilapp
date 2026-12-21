<!-- Currency converter: converts as you type, with the last known rates. -->
<script>
  import { onMount } from 'svelte';
  import * as api from './ratesApi.js';
  import {
    convert,
    currencyGroups,
    currencyName,
    formatAmount,
    isStale,
    parseAmount,
  } from './currency.js';
  import Icon from './Icon.svelte';

  /** @type {import('./currency.js').Rates | null} */
  let table = $state(null);
  let refreshing = $state(false);
  let failed = $state(false);

  const pair = api.loadPair();
  let from = $state(pair.from);
  let to = $state(pair.to);
  let amountText = $state('100');
  let turned = $state(false);

  let rates = $derived(table?.rates ?? {});
  let ready = $derived(Object.keys(rates).length > 0);
  let groups = $derived(currencyGroups(rates));
  let amount = $derived(parseAmount(amountText));
  let result = $derived(amount === null ? null : convert(amount, from, to, rates));
  let unitRate = $derived(convert(1, from, to, rates));

  async function load() {
    const loaded = await api.getRates();
    // A saved currency the service no longer offers must not break the lists.
    if (Object.keys(loaded.rates).length > 0) {
      if (!loaded.rates[from]) from = 'EUR';
      if (!loaded.rates[to]) to = 'USD';
    }
    table = loaded;
  }

  async function refresh() {
    if (refreshing) return;
    refreshing = true;
    failed = false;
    try {
      await api.refreshRates();
    } catch {
      refreshing = false;
      failed = true;
    }
  }

  onMount(() => {
    const unsubscribe = api.onRatesChanged(async (change) => {
      if (change.ok) await load().catch(() => (failed = true));
      else failed = true;
      refreshing = false;
    });
    load()
      .catch(() => {})
      .then(() => {
        if (!table || !ready || isStale(table, Date.now())) refresh();
      });
    return unsubscribe;
  });

  function swap() {
    [from, to] = [to, from];
    turned = !turned;
    api.savePair(from, to);
  }

  /** @param {number} ms */
  function formatUpdate(ms) {
    return new Date(ms).toLocaleDateString('fr-FR', {
      weekday: 'long',
      day: 'numeric',
      month: 'long',
    });
  }
</script>

{#snippet options()}
  <optgroup label="Courantes">
    {#each groups.common as code (code)}
      <option value={code}>{code} · {currencyName(code)}</option>
    {/each}
  </optgroup>
  <optgroup label="Toutes les autres">
    {#each groups.others as code (code)}
      <option value={code}>{code} · {currencyName(code)}</option>
    {/each}
  </optgroup>
{/snippet}

<section class="welcome converter-hero">
  <p class="eyebrow">Convertisseur de devises</p>
  <h2>Combien ça <span class="gradient-text">fait ?</span></h2>
</section>

{#if ready}
  <section class="converter">
    <div class="money">
      <label for="amount">Montant</label>
      <input
        id="amount"
        class="money-value"
        bind:value={amountText}
        inputmode="decimal"
        autocomplete="off"
        maxlength="24"
        placeholder="0"
        aria-invalid={amountText.trim() !== '' && amount === null}
        onfocus={(event) => event.currentTarget.select()}
      />
      <div class="select-wrap">
        <select
          class="currency-from"
          bind:value={from}
          onchange={() => api.savePair(from, to)}
          aria-label="Devise de départ"
        >
          {@render options()}
        </select>
        <Icon name="chevron" size={14} />
      </div>
    </div>

    <button type="button" class={['swap', { turned }]} aria-label="Inverser les devises" onclick={swap}>
      <Icon name="swap" size={20} />
    </button>

    <div class="money">
      <span class="money-label">Résultat</span>
      <output class="money-value gradient-text" for="amount" aria-live="polite">
        {result === null ? '-' : formatAmount(result, to)}
      </output>
      <div class="select-wrap">
        <select
          class="currency-to"
          bind:value={to}
          onchange={() => api.savePair(from, to)}
          aria-label="Devise d'arrivée"
        >
          {@render options()}
        </select>
        <Icon name="chevron" size={14} />
      </div>
    </div>

    {#if amountText.trim() !== '' && amount === null}
      <p class="error" role="alert">Écris un montant, par exemple 1 250,50.</p>
    {:else if unitRate !== null}
      <p class="unit-rate">1 {from} = {formatAmount(unitRate, to, true)} {to}</p>
    {/if}
  </section>
{:else if refreshing || !failed}
  <div class="empty" role="status">
    <div class="empty-art" aria-hidden="true">
      <span class="empty-icon spinning"><Icon name="refresh" size={28} /></span>
    </div>
    <h3>Chargement des taux…</h3>
  </div>
{:else}
  <div class="empty" role="alert">
    <div class="empty-art" aria-hidden="true">
      <span class="empty-icon"><Icon name="coins" size={30} /></span>
    </div>
    <h3>Pas encore de taux</h3>
    <p>Connecte-toi à Internet une première fois. Ensuite, le convertisseur marche aussi hors ligne.</p>
    <button type="button" class="primary retry" onclick={refresh}>Réessayer</button>
  </div>
{/if}

{#if ready && table}
  <section class="rates-info">
    <div>
      <p>Taux du {formatUpdate(table.updated_at)}</p>
      {#if failed}
        <p class="rates-warning" role="status">
          Mise à jour impossible. Les derniers taux connus sont utilisés.
        </p>
      {/if}
    </div>
    <button
      type="button"
      class="icon refresh"
      aria-label="Mettre à jour les taux"
      disabled={refreshing}
      onclick={refresh}
    ><span class={{ spinning: refreshing }}><Icon name="refresh" size={18} /></span></button>
  </section>
{/if}

<p class="rates-source">
  Taux indicatifs, mis à jour une fois par jour.<br />
  <a href={api.SOURCE_URL} target="_blank" rel="noreferrer" onclick={api.openSource}
    >Rates By Exchange Rate API</a>
</p>
