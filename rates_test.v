module main

import json2
import os
import vulpi.plugins.storage

const good_reply = '{"result":"success","provider":"x","time_last_update_unix":1797811351,"time_next_update_unix":1797899101,"base_code":"EUR","rates":{"EUR":1,"USD":1.068314,"XOF":655.957}}'

fn rates_temp_dir(name string) string {
	dir := os.join_path(os.temp_dir(), 'mobilapp_rates_${name}_${os.getpid()}')
	os.rmdir_all(dir) or {}
	return dir
}

fn offline(_url string) !string {
	return error('offline')
}

fn reply_good(url string) !string {
	assert url == 'https://open.er-api.com/v6/latest/EUR'
	return good_reply
}

fn test_parse_rates() {
	r := parse_rates(good_reply)!
	assert r.base == 'EUR' && r.rates.len == 3
	assert r.rates['EUR'] == 1.0 && r.rates['XOF'] == 655.957
	assert r.updated_at == 1797811351000 && r.next_update_at == 1797899101000
}

fn test_parse_rates_rejects_unusable_replies() {
	for bad in [
		'',
		'<html>blocked</html>',
		'{}',
		good_reply.replace('success', 'error'),
		good_reply.replace('"base_code":"EUR"', '"base_code":"USD"'),
		good_reply.replace('655.957', '0'),
		good_reply.replace('655.957', '-3'),
		good_reply.replace('"XOF"', '"<b>"'),
		good_reply.replace('"EUR":1,', '"EUR":2,'),
		good_reply.replace('1797811351', '0'),
	] {
		if _ := parse_rates(bad) {
			assert false, 'accepted: ${bad}'
		}
	}
}

fn test_refresh_saves_rates_for_offline_use() {
	dir := rates_temp_dir('save')
	defer { os.rmdir_all(dir) or {} }
	mut store := new_rates_store(dir, reply_good)!
	assert json2.decode[Rates](store.get())!.rates.len == 0 // nothing yet
	assert store.begin_refresh()
	store.refresh()!
	assert json2.decode[Rates](store.get())!.rates['USD'] == 1.068314
	assert os.ls(dir)! == ['rates.json']

	// Next start, without network: saved rates, kept after a failure.
	mut later := new_rates_store(dir, offline)!
	assert later.begin_refresh()
	if _ := later.refresh() {
		assert false, 'offline refresh succeeded'
	}
	assert json2.decode[Rates](later.get())!.rates['XOF'] == 655.957
}

fn test_only_one_refresh_at_a_time() {
	dir := rates_temp_dir('single')
	defer { os.rmdir_all(dir) or {} }
	mut store := new_rates_store(dir, offline)!
	assert store.begin_refresh()
	assert !store.begin_refresh()
	store.refresh() or {}
	assert store.begin_refresh() // free again, even after a failure
}

fn test_refresh_and_notify_reports_from_a_thread() {
	dir := rates_temp_dir('notify')
	defer { os.rmdir_all(dir) or {} }
	events := chan string{cap: 2}
	emit := fn [events] (payload string) {
		events <- payload
	}
	mut good := new_rates_store(dir, reply_good)!
	good.begin_refresh()
	t := spawn refresh_and_notify(mut good, emit)
	t.wait()
	success := <-events
	assert success == '{"ok":true,"error":""}'
	mut bad := new_rates_store(dir, offline)!
	bad.begin_refresh()
	refresh_and_notify(mut bad, emit)
	failure := <-events
	assert failure == '{"ok":false,"error":"offline"}'
}

fn test_corrupt_saved_rates_are_ignored() {
	dir := rates_temp_dir('corrupt')
	defer { os.rmdir_all(dir) or {} }
	for bad in ['garbage', '{"base":"EUR","updated_at":1,"rates":{"EUR":1,"USD":0}}'] {
		storage.new_store(dir)!.set(rates_key, bad)!
		mut store := new_rates_store(dir, offline)!
		assert json2.decode[Rates](store.get())!.rates.len == 0
	}
}

fn test_rates_commands_are_granted() {
	perms := app_permissions()
	for cmd in rates_commands {
		assert perms.check(cmd, window_name, app_origin)
	}
}
