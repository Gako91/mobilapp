module main

import io

fn main() {
	mut bytes_ := 'abcdef'.bytes()

	assert io.copy_bytes(mut bytes_[2..], bytes_[..4]) == 4
	assert bytes_.bytestr() == 'ababcd'
	println('Hello World!')
}
