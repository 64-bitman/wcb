module wcb::test::connection;

import wcb;
import wcb::connection @public;
import std::io;
import std::collections::ringbuffer;
import std::core::test;
import libc;

struct TestSocket (WcbSocket) @local
{
	ByteBuffer buf;
	RingBuffer{Fd, 128} fds;
}

fn void TestSocket.init(&self)
{
	self.buf.init(tmem, 4096);
	self.fds.init();
}

fn void TestSocket.release(&self) @dynamic
{
	self.buf.free();
}

fn sz? TestSocket.read(&self, char[] buf, Fd[] fds, sz* fds_read) @dynamic
{
	*fds_read = self.fds.pop_first_into(fds).len;
	return self.buf.read(buf)!!;
}

fn sz? TestSocket.write(&self, char[] buf, Fd[] fds, sz* fds_written) @dynamic
{
	self.fds.push_all(fds);
	*fds_written = fds.len;
	return self.buf.write(buf)!!;
}

fn void TestSocket.close(&self, Fd fd) @dynamic @unused
{
}

fn Fd? TestSocket.dup(&self, Fd fd) @dynamic
{
	return fd;
}

TestSocket socket;
WcbConnection ct;

fn void setup()
{
	socket.init();
	ct.init(tmem, &socket);
}

fn void teardown()
{
	ct.release();
}

fn void test_basic() @test => @pool()
{
	test::@setup(&setup, &teardown);

	ct.write(1, 0, WcbArgType.INT, WcbArgType.STRING, 12, "hello")!!;
	ct.flush()!!;

	WcbMessage msg;

	test::@check(ct.get_message(&msg)!!);

	test::eq(msg.obj_id, (WcbId)1);
	test::eq(msg.opcode, (WcbHalfWord)0);

	test::eq(msg.get_word()!!, (WcbWord)12);

	bool is_null = false;
	String str   = msg.get_string(&is_null)!!;
	test::eq(str, "hello");
	// Should aligned to word size. This doesn't really work because it we don't
	// control what memory address the string gets, but oh well.
	test::@check(mem::ptr_is_aligned(str.ptr, WcbWord::alignment));

	test::@error(msg.get_string(&is_null), connection::MESSAGE_TOO_SHORT);

	test::@check(!ct.get_message(&msg)!!);
}

// Test sending multiple messages
fn void test_multiple() @test => @pool()
{
	test::@setup(&setup, &teardown);

	ct.write(1, 0, WcbArgType.INT, WcbArgType.INT, 99, 100)!!;
	ct.write(1, 0, WcbArgType.INT, WcbArgType.INT, 101, 102)!!;
	ct.write(1, 0, WcbArgType.INT, WcbArgType.INT, 103, 104)!!;
	ct.flush()!!;

	WcbMessage msg1;
	WcbMessage msg2;
	WcbMessage msg3;

	test::@check(ct.get_message(&msg1)!!);
	test::@check(ct.get_message(&msg2)!!);
	test::@check(ct.get_message(&msg3)!!);

	WcbMessage*[] msgs = { &msg1, &msg2, &msg3 };
	WcbWord i          = 99;

	foreach (msg : msgs)
	{
		test::eq(msg.obj_id, (WcbId)1);
		test::eq(msg.opcode, (WcbHalfWord)0);

		test::eq(msg.get_word()!!, i++);
		test::eq(msg.get_word()!!, i++);
	}
}

// Test string arguments (also tests array arguments as well)
fn void test_strings() @test => @pool()
{
	test::@setup(&setup, &teardown);

	ct.write(
		1,
		0,
		WcbArgType.STRING,
		WcbArgType.STRING,
		WcbArgType.STRING,
		"hel", // Exact multiple of word size
		{ }, // null string
		"" // Should also send nul byte?
	)!!;
	ct.flush()!!;

	WcbMessage msg;

	test::@check(ct.get_message(&msg)!!);

	bool is_null = false;

	test::eq(msg.get_string(&is_null)!!, "hel");
	test::eq(msg.get_string(&is_null)!!, (String) { });
	test::@check(is_null);
	test::eq(msg.get_string(&is_null)!!, (String) { });
	test::@check(is_null);
}

// Test invalid strings/arrays
fn void test_invalid() @test => @pool()
{
	test::@setup(&setup, &teardown);

	char[] str = { 1, 0, 2, 3, 0 };

	ct.write(1, 0, WcbArgType.STRING, str)!!;
	ct.flush()!!;

	WcbMessage msg;

	test::@check(ct.get_message(&msg)!!);

	bool is_null = false;
	test::@error(msg.get_string(&is_null), connection::INVALID_STRING);
}

// Test fd args
fn void test_fd() @test => @pool()
{
	test::@setup(&setup, &teardown);

	ct.write(1, 0, WcbArgType.FD, WcbArgType.FD, 100, 200)!!;
	ct.flush()!!;

	WcbMessage msg;

	test::@check(ct.get_message(&msg)!!);
	test::eq(msg.get_fd()!!, 100);
	test::eq(msg.get_fd()!!, 200);
	test::@error(msg.get_fd(), connection::EXPECTED_FD);
}

fn void test_unmarshal() @test => @pool()
{
	WcbMessageDesc desc = {
		.name = "test",
		.n_fd_args = 0,
		.since = 1,
		.signature = {
			{ .type = INT },
			{ .type = STRING, .nullable = false }
		},
		.arg_interfaces = { null, null }
	};

	test::@setup(&setup, &teardown);

	ct.write(1, 0, WcbArgType.INT, WcbArgType.STRING, 12, "Hello")!!;
	ct.flush()!!;

	WcbMessage msg;
	WcbArg[20] args_base;
	WcbArg[] args;

	test::@check(ct.get_message(&msg)!!);
	args = msg.unmarshal(&desc, args_base[..])!!;

	test::eq(args.len, 2);
	test::eq(args[0].i, 12);
	test::eq(args[1].s, "Hello");

	// Invalid
	ct.write(1, 0, WcbArgType.INT, WcbArgType.STRING, 11, { })!!;
	ct.flush()!!;

	test::@check(ct.get_message(&msg)!!);
	test::@error(
		msg.unmarshal(&desc, args_base[..]),
		connection::NULL_ARG_NOT_EXPECTED
	);

	// Connection is left in undefined state, must reset
	teardown();
	setup();

	// Should be OK
	ct.write(1, 0, WcbArgType.INT, WcbArgType.STRING, 13, "")!!;
	ct.flush()!!;

	test::@check(ct.get_message(&msg)!!);
	args = msg.unmarshal(&desc, args_base[..])!!;
	test::eq(args[0].i, 13);
	test::eq(args[1].s, "");
}
