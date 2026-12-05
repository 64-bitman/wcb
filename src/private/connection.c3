module wcb::connection @private;

import wcb;
import wcb::table @public;
import wcb::array @public;
import libc;

excuse
{
	INVALID_MESSAGE_LENGTH,
	MESSAGE_TOO_BIG,
	MESSAGE_TOO_SHORT,
	INVALID_STRING,
	EXPECTED_FD,
	NULL_ARG_NOT_EXPECTED,
	UNKNOWN_OBJECT,
	INVALID_OBJECT
}

// None of the methods should block (except "poll()")
interface WcbSocket
{
	fn sz? read(char[] buf, Fd[] fds, sz* fds_read);
	fn sz? write(char[] buf, Fd[] fds, sz* fds_written);

	fn void close(Fd fd);
	fn Fd? dup(Fd fd);

	fn void? poll(bool* readable, bool* writable) @optional;
	fn void release() @optional;
}

struct WcbMessage
{
	WcbConnection* ct;

	WcbId obj_id;
	WcbHalfWord opcode;

	WcbWord[] args;
	uint offset; // In words
}

struct WcbConnection
{
	WcbSocket socket;

	// Align buffer to word size, so that we can directly read off the buffer.
	Buffer{char, sz, WcbWord::alignment} buf;
	Buffer{char, sz, 0} out;
	Buffer{Fd, sz, 0} in_fds;
	Buffer{Fd, sz, 0} out_fds;
}

fn void WcbConnection.init(&self, Allocator allocator, WcbSocket socket)
{
	self.buf.init(allocator);
	self.out.init(allocator);
	self.in_fds.init(allocator);
	self.out_fds.init(allocator);
	self.socket = socket;
}

fn void WcbConnection.release(&self)
{
	if (&self.socket.release) self.socket.release();

	self.buf.release();
	self.out.release();
	self.in_fds.release();
	self.out_fds.release();
}

fn WcbSocket WcbConnection.get_socket(&self) @inline
{
	return self.socket;
}

<*
 Get a single message from the connection. The message will only be valid until
 the next call.

 @param [&out] msg : "Message struct to use"
 @return "If successful or not"
*>
fn bool? WcbConnection.get_message(&self, WcbMessage* msg)
{
	// If current ready words is less than header size, do another read.
	if (self.buf.len() < WcbWord::size * 2)
	{
		self.buf.compact();
		self.in_fds.compact();

		char[] buf  = self.buf.array_view(core::MESSAGE_MAX_LEN * 2)!;
		Fd[] in_fds = self.in_fds.array_view(core::MESSAGE_MAX_FDS)!;

		sz fd_r;
		sz r;

		fd_r = 0;
		r = self.socket.read(buf, in_fds, &fd_r)!;
		self.buf.increment(r);
		self.in_fds.increment(fd_r);
	}

	WcbWord* header = (WcbWord*)self.buf.get_data(WcbWord::size * 2);

	if (header == null) return false;

	WcbHalfWord msg_len = (WcbHalfWord)(header[1] >> 16);

	// Message must be at least 8 bytes and a multiple of word size
	if (msg_len < 8 || (msg_len & 3) != 0)
	{
		return INVALID_MESSAGE_LENGTH~;
	}

	if (msg_len > core::MESSAGE_MAX_LEN) return MESSAGE_TOO_BIG~;

	WcbHalfWord args_len = msg_len - WcbWord::size * 2;
	WcbWord* args        = (WcbWord*)self.buf.get_data(args_len);

	if (args == null) return false; // Not enough data

	msg.ct = self;
	msg.obj_id = header[0];
	msg.opcode = (WcbHalfWord)(header[1] & 0x0000ffff);
	msg.args = args[:args_len << 2];
	msg.offset = 0;

	return true;
}

fn sz WcbMessage.remaining_words(&self) @inline
{
	return self.args.len - self.offset;
}

<*
 Consume a word from the message.
*>
fn WcbWord? WcbMessage.get_word(&self) @inline
{
	if (self.remaining_words() == 0) return MESSAGE_TOO_SHORT~;

	return self.args[self.offset++];
}

<*
 Consume an array from the message and return it. If length is zero, an empty
 slice is returned.
*>
fn char[]? WcbMessage.get_array(&self) @inline
{
	uint len = self.get_word()!;

	if (len == 0) return { };

	if (len > self.remaining_words() * WcbWord::size)
	{
		return MESSAGE_TOO_SHORT~;
	}

	sz wordlen        = mem::aligned_offset(len, WcbWord::size) >> 2;
	WcbWord[] wordarr = self.args[self.offset:wordlen];

	self.offset += (uint)wordlen;
	// Turn into a char slice with actual length of array/string
	return ((char*)wordarr.ptr)[:len];
}

<*
 Consume a string from the message and return it. Checks if string is valid.

 @param [&out] is_null : "If string was received as null"
*>
fn String? WcbMessage.get_string(&self, bool* is_null) @inline
{
	char[] bytes = self.get_array()!;

	any test;

	if (bytes == { })
	{
		*is_null = true;
		return { };
	}

	// String must be NUL terminated, but not have any interior
	// NUL bytes.
	if (libc::memchr(bytes.ptr, '\0', bytes.len) != bytes.ptr + bytes.len - 1)
	{
		return INVALID_STRING~;
	}

	return (String)bytes[:bytes.len - 1]; // Don't include NUL byte
}

<*
 Consume a file descriptor from the message.
*>
fn Fd? WcbMessage.get_fd(&self) @inline
{
	Fd* ptr = self.ct.in_fds.get_data(1);

	if (ptr == null) return EXPECTED_FD~;

	return *ptr;
}

<*
 Unmarshal the message arguments into "args", using the message description.
 Returns slice containing parsed arguments.
*>
fn WcbArg[]? WcbMessage.unmarshal(&self, WcbMessageDesc* desc, WcbArg[] args)
{
	if (desc.signature.len > args.len)
	{
		unreachable("Message %s has too many arguments!", desc.name);
	}

	sz n_parsed = 0;

	defer catch discard_arguments(self.ct.socket, desc, args[:n_parsed]);

	foreach (arg_idx, WcbArgSignature sig : desc.signature)
	{
		switch (sig.type)
		{
			case INT:
			case UINT:
			case FIXED:
				args[arg_idx].u = self.get_word()!;
			case STRING:
				bool is_null = false;
				args[arg_idx].s = self.get_string(&is_null)!;

				if (is_null && !sig.nullable) return NULL_ARG_NOT_EXPECTED~;
			case ARRAY:
				args[arg_idx].a = self.get_array()!;
			case OBJECT:
			case NEW_ID:
				args[arg_idx].n = self.get_word()!;
				if (args[arg_idx].n == 0
					&& (!sig.nullable || sig.type == NEW_ID))
				{
					return NULL_ARG_NOT_EXPECTED~;
				}
			case FD:
				args[arg_idx].h = self.get_fd()!;
		}
		n_parsed++;
	}

	return args[:desc.signature.len];
}

fn void discard_arguments(
	WcbSocket socket,
	WcbMessageDesc* desc,
	WcbArg[] args
) @inline
{
	// Close any fd args that we have read
	foreach (i, s : desc.signature[:args.len])
	{
		if (s.type != FD) continue;
		socket.close(args[i].h);
	}
}

<*
 Lookup all object arguments and update the argument list.
*>
fn void? lookup_objects(WcbMessageDesc* desc, WcbTable* objects, WcbArg[] args)
{
	foreach (arg_idx, WcbArgSignature sig : desc.signature)
	{
		if (sig.type != OBJECT) continue;

		any lookup = objects.lookup(args[arg_idx].n)!;

		if (lookup.type == WcbInterface::typeid)
		{
			// Object is a zombie, just set arg to null
			args[arg_idx].o = null;
			continue;
		}
		else if (lookup == null)
		{
			return UNKNOWN_OBJECT~;
		}

		WcbObject obj           = (WcbObject)lookup;
		WcbInterface* obj_iface = obj.get_interface();

		// Check if interface matches
		if (obj_iface.equal(
			desc.arg_interfaces[arg_idx]
		)) return INVALID_OBJECT~;

		args[arg_idx].o = lookup;
	}
}

macro void? write_words(WcbConnection* ct, WcbWord[] word) @local
{
	ct.out.concat(((char*)word.ptr)[:WcbWord::size * word.len])!;
}

macro void? write_word(WcbConnection* ct, WcbWord word) @local
{
	ct.out.concat(((char*)&word)[:WcbWord::size])!;
}

<*
 Write a message to the output buffer. The variadic arguments should be argument
 types (WcbArgType), followed by the argument values.
*>
macro void? WcbConnection.write(&self, WcbId obj_id, WcbHalfWord opcode, ...)
{
	var $n_args = $vaarg.len / 2;
	sz msg_words = 2; // Message length includes header
	sz n_bytes;
	var $n_fds = 0;

	// Find size of message arguments
	$for var $i = 0; $i < $n_args; $i++:
		$if $reflect($vaarg[$i]).type != WcbArgType:
			$error("Argument type is not WcbArgType!");
		$endif

		$switch ($vaarg[$i]):
			$case WcbArgType.INT:
			$case WcbArgType.UINT:
			$case WcbArgType.FIXED:
			$case WcbArgType.OBJECT:
			$case WcbArgType.NEW_ID:
				msg_words++;
			$case WcbArgType.STRING:
			$case WcbArgType.ARRAY:
				n_bytes = $vaarg[$n_args + $i].len;

				$if $vaarg[$i] == WcbArgType.STRING:
					// Count the NUL terminator, unless the string is null
					if (((String)$vaarg[$n_args + $i]).ptr != null) n_bytes++;
				$endif

				msg_words += 1 + (mem::aligned_offset(
					n_bytes,
					WcbWord::size
				) >> 2);
			$case WcbArgType.FD:
				$n_fds++;
		$endswitch
	$endfor

	$if $n_fds > core::MESSAGE_MAX_FDS:
		$error("Message has too many fd args!");
	$endif

	if (msg_words > core::MESSAGE_MAX_LEN >> 2) return MESSAGE_TOO_BIG~;

	WcbHalfWord msg_len = (WcbHalfWord)msg_words * 4;

	WcbWord[2] header = {
		obj_id,
		((WcbWord)msg_len << 16) | (opcode & 0xffff)
	};

	write_words(self, header[..])!;

	WcbWord slen;
	sz min;
	Fd fd;

	$for var $i = 0; $i < $n_args; $i++:
		$switch ($vaarg[$i]):
			$case INT:
			$case UINT:
			$case FIXED:
			$case OBJECT:
			$case NEW_ID:
				write_word(self, (WcbWord)$vaarg[$n_args + $i])!;
			$case STRING:
			$case ARRAY:
				slen = $vaarg[$n_args + $i].len; // In bytes
				min = (slen & ~3U);

				$if $vaarg[$i] == STRING:
					// Length includes NUL, unless the string is null
					if (((String)$vaarg[$n_args + $i]).ptr != null) slen++;
				$endif

				write_word(self, slen)!;

				if (slen > 0)
				{
					self.out.concat($vaarg[$n_args + $i])!;

					$if $vaarg[$i] == STRING:
						self.out.append('\0')!;
					$endif

					// If length if not a multiple of word size, copy leftover
					// bytes.
					if (slen - min > 0)
					{
						char[4] buf;

						self.out.concat(buf[(slen - min)..])!;
					}
				}
			$case FD:
				// If duping fd fails, then its fatal anyways
				fd = self.socket.dup($vaarg[$n_args + $i])!;
				if (catch err = self.out_fds.append(fd))
				{
					self.socket.close(fd);
					return err~;
				}
		$endswitch
	$endfor
}

<*
 Flush the output buffer, and return total number of bytes written. This method
 never blocks.
*>
fn sz? WcbConnection.flush(&self)
{
	char[] buf = self.out.slice_view();
	Fd[] fds   = self.out_fds.slice_view();

	sz fds_w;
	sz w = self.socket.write(buf, fds, &fds_w)!;

	self.out.advance(w);
	self.out_fds.advance(fds_w);

	return w;
}

<*
 Return number of bytes pending in the output buffer
*>
fn sz WcbConnection.pending_output(&self)
{
	return self.out.len();
}
