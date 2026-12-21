// Exchange rates for the currency converter. The page cannot reach the
// network (Vulpi's CSP), so V downloads the rates, checks them, keeps them
// on disk for offline use, and tells the page with a `rates.changed` event.
module main

import json2
import math
import sync
import time
import vulpi.plugins.http
import vulpi.plugins.opener
import vulpi.plugins.share
import vulpi.plugins.storage

const command_rates_get = 'rates.get'
const command_rates_refresh = 'rates.refresh'
const command_rates_open_source = 'rates.open_source'

const rates_commands = [command_rates_get, command_rates_refresh, command_rates_open_source]

// event_rates_changed is pushed when a refresh ends, well or not.
const event_rates_changed = 'rates.changed'

const rates_key = 'rates'
const rates_host = 'open.er-api.com'
const rates_url = 'https://${rates_host}/v6/latest/EUR'
const rates_base = 'EUR'
const rates_max_bytes = 64 * 1024

// rates_source_url is the attribution link the free service requires.
const rates_source_url = 'https://www.exchangerate-api.com'

// Rates holds how much of each currency one unit of `base` buys.
// `rates` is empty until the first successful download.
struct Rates {
	base           string
	updated_at     i64 // Unix time in milliseconds, set by the service
	next_update_at i64 // when the service publishes the next rates
	rates          map[string]f64
}

// RatesResponse is the part of the service's reply that is used.
struct RatesResponse {
	result                string
	base_code             string
	time_last_update_unix i64
	time_next_update_unix i64
	rates                 map[string]f64
}

// RatesChanged is the payload of the `rates.changed` event.
struct RatesChanged {
	ok    bool
	error string
}

// RatesStore holds the latest rates. A refresh runs in its own thread, so
// `mu` guards every field below it.
@[heap]
struct RatesStore {
	fetch fn (url string) !string @[required]
mut:
	mu         sync.Mutex
	current    Rates
	refreshing bool
	backing    storage.Store
}

// new_rates_store opens the store under `data_dir` with the saved rates.
// Unreadable saved rates are ignored: they can be downloaded again.
fn new_rates_store(data_dir string, fetch fn (url string) !string) !&RatesStore {
	backing := storage.new_store(data_dir)!
	mut current := Rates{}
	if backing.has(rates_key) {
		raw := backing.get(rates_key) or { '' }
		saved := json2.decode[Rates](raw) or { Rates{} }
		if check_rates(saved) {
			current = saved
		}
	}
	return &RatesStore{
		fetch:   fetch
		current: current
		backing: backing
	}
}

// download_rates is the real `fetch`: HTTPS, to the rates host only.
fn download_rates(url string) !string {
	client := http.HttpClient{
		allowed_hosts: [rates_host]
		max_bytes:     rates_max_bytes
	}
	resp := client.request(http.RequestOptions{ method: .get, url: url })!
	if resp.status_code != 200 {
		return error('mobilapp: rates service replied ${resp.status_code}')
	}
	return resp.body
}

// check_rates tells whether `r` can be used to convert: known base, sane
// codes, and only finite positive rates (they are used as divisors).
fn check_rates(r Rates) bool {
	if r.base != rates_base || r.updated_at <= 0 || r.rates.len < 2 || r.rates[r.base] != 1.0 {
		return false
	}
	for code, rate in r.rates {
		if code.len != 3 || !code.bytes().all(it.is_capital()) {
			return false
		}
		if math.is_nan(rate) || math.is_inf(rate, 0) || rate <= 0 {
			return false
		}
	}
	return true
}

// parse_rates decodes and checks a reply of the rates service.
fn parse_rates(body string) !Rates {
	resp := json2.decode[RatesResponse](body) or {
		return error('mobilapp: unreadable reply from the rates service')
	}
	rates := Rates{
		base:           resp.base_code
		updated_at:     resp.time_last_update_unix * 1000
		next_update_at: resp.time_next_update_unix * 1000
		rates:          resp.rates
	}
	if resp.result != 'success' || !check_rates(rates) {
		return error('mobilapp: invalid reply from the rates service')
	}
	return rates
}

// get returns the current rates as JSON.
fn (mut s RatesStore) get() string {
	s.mu.lock()
	defer { s.mu.unlock() }
	return json2.encode(s.current)
}

// begin_refresh reserves the refresh; it returns false if one is running.
fn (mut s RatesStore) begin_refresh() bool {
	s.mu.lock()
	defer { s.mu.unlock() }
	if s.refreshing {
		return false
	}
	s.refreshing = true
	return true
}

// refresh downloads the rates after a successful begin_refresh. On failure
// the previous rates stay in use.
fn (mut s RatesStore) refresh() ! {
	defer {
		s.mu.lock()
		s.refreshing = false
		s.mu.unlock()
	}
	// Not under the lock: `get` must answer during a slow download.
	body := s.fetch(rates_url)!
	rates := parse_rates(body)!
	s.mu.lock()
	defer { s.mu.unlock() }
	s.current = rates
	// The rates are usable even if they could not be saved for later.
	write_json_atomic(mut s.backing, rates_key, json2.encode(rates)) or {
		eprintln('mobilapp: save rates: ${err}')
	}
}

// refresh_and_notify runs a reserved refresh and hands the JSON payload of
// `rates.changed` to `emit`. Meant to run in its own thread.
fn refresh_and_notify(mut s RatesStore, emit fn (payload string)) {
	mut result := RatesChanged{
		ok: true
	}
	started := time.now()
	s.refresh() or {
		eprintln('mobilapp: refresh rates after ${time.since(started).milliseconds()} ms: ${err}')
		result = RatesChanged{
			error: err.msg()
		}
	}
	emit(json2.encode(result))
}

// open_rates_source opens the service's site: in the browser on desktop.
// Vulpi cannot open a browser on mobile, so the link goes to the share sheet.
fn open_rates_source() ! {
	if share.can_share() {
		share.share(title: 'Rates By Exchange Rate API', url: rates_source_url)!
		return
	}
	opener.new_opener(opener.OpenerConfig{}).open_url(rates_source_url, '')!
}
