module wcb::client;

import wcb::protocol::client::wayland;
import wcb::types;
import wcb::core;
import wcb::connection @public;
import wcb::table @public;

excuse
{
	DISPLAY_ERROR
}

typedef PrivDisplay (WlDisplayEvents) @local = inline WcbDisplay;

struct WcbDisplay
{
	Allocator allocator;
	WcbConnection ct;
	WcbTable objects;

	WlDisplay display;

	WcbId errid; // If not 0, then a fatal error has occured
	uint errcode;
	String errmsg; // Allocated!
}

struct WcbProxy
{
	WcbId id;
	WcbVersion version;
	WcbDisplay* display;
}

fn void? WcbDisplay.init(&self, Allocator allocator, WcbSocket socket)
{
	self.allocator = allocator;
	self.ct.init(allocator, socket);
	self.objects.init(CLIENT, allocator);

	defer catch self.destroy();

	self.display.id = 1;
	self.display.version = 1;
	self.display.display = self;
	(void)self.objects.insert(&self.display)!!;
	self.display.set_impl((PrivDisplay*)self);

	self.errid = 0;
}

fn void WcbDisplay.destroy(&self)
{
	self.display.destroy()!!; // Shouldn't fail

	self.ct.release();
	self.objects.release();

	if (self.errid != 0) self.errmsg.free(self.allocator);
}

<*
 Flush all requests from the display to the compositor. This does not block.

 @return "If all pending requests were flushed"
*>
fn bool? WcbDisplay.flush(&self)
{
	if (self.errid != 0) return DISPLAY_ERROR~;

	while (true)
	{
		sz w = self.ct.flush()!;
		if (w == 0) break;
	}
	return self.ct.pending_output() == 0;
}

fn void? PrivDisplay.error(
	&self,
	WlDisplay* proxy @unused,
	WcbId id,
	uint code,
	String msg
) @dynamic
{
	String old;
	if (self.errid != 0) old = self.errmsg;
	defer try old.free(self.allocator);

	self.errmsg = msg.copy_try(self.allocator)!;
	self.errid = id;
	self.errcode = code;
}

fn void? PrivDisplay.delete_id(
	&self,
	WlDisplay* proxy @unused,
	uint id
) @dynamic
{
	self.objects.remove(id)!;
}

<*
 Dispatch pending events on the socket without blocking.

 @param max_events : "Optional maximum number of events to dispatch"
 @return "Number of events dispatched"
*>
fn sz? WcbDisplay.dispatch_pending(&self, sz max_events = 0)
{
	if (self.errid != 0) return DISPLAY_ERROR~;

	WcbSocket socket = self.ct.get_socket();
	sz n_dispatched  = 0;

	while (n_dispatched < max_events)
	{
		WcbMessage msg;

		if (!self.ct.get_message(&msg)!) break;

		WcbObject obj;
		WcbInterface* iface;
		WcbMessageDesc* desc;

		any lookup = self.objects.lookup(msg.obj_id)!;

		if (lookup.type == WcbInterface::typeid)
		{
			// Object is a zombie, discard the message
			iface = (WcbInterface*)lookup;
			desc = iface.get_message(msg.opcode, EVENT)!;

			for (sz i = 0; i < desc.n_fd_args; i++)
			{
				socket.close(msg.get_fd()!);
			}
			continue;
		}
		else if (lookup == null)
		{
			// Object does not exist/has been destroyed already
			continue;
		}

		obj = (WcbObject)lookup;
		iface = obj.get_interface();
		desc = iface.get_message(msg.opcode, EVENT)!;

		WcbArg[core::MESSAGE_MAX_ARGS] args_arr;
		WcbArg[] args;

		args = msg.unmarshal(desc, args_arr[..])!;

		{
			defer catch connection::discard_arguments(socket, desc, args);
			connection::lookup_objects(desc, &self.objects, args)!;
		}

		// Dispatcher takes ownership of arguments, even if there is an error.
		// This is unless it is explicitly returned that it wasn't handled.
		if (!obj.dispatch(msg.opcode, args)!)
		{
			connection::discard_arguments(socket, desc, args);
		}
		n_dispatched++;
	}

	return n_dispatched;
}

<*
 Block until there are events to be read from the display. Returns number of
 events dispatched.
*>
fn sz? WcbDisplay.dispatch(&self, sz max_events = 0)
{
	WcbSocket socket = self.ct.get_socket();
	sz n_dispatched  = self.dispatch_pending(max_events: max_events)!;

	if (n_dispatched > 0 || !&socket.poll) return n_dispatched;

	while (true)
	{
		bool res = self.flush()!;

		if (res) break;

		while (true)
		{
			bool writable = true;

			socket.poll(null, &writable)!;
			if (writable) break;
		}
	}

	while (true)
	{
		bool readable = true;

		socket.poll(&readable, null)!;
		if (readable) break;
	}

	return self.dispatch_pending(max_events: max_events)!;
}

struct WcbCallback (WlCallbackEvents) @local
{
	inline WlCallback proxy;
	bool got_done;
}

fn void? WcbCallback.done(&self, WlCallback* proxy, uint data @unused) @dynamic
{
	self.got_done = true;
	self.destroy()!;
}

<*
 Do a roundtrip on the display and block. This internally calls wl_display.sync
 and waits for the wl_callback.done event. Returns number of events dispatched
 in total.
*>
fn sz? WcbDisplay.roundtrip(&self)
{
	if (self.errid != 0) return DISPLAY_ERROR~;

	WcbCallback cb;

	self.display.sync(&cb)!;
	cb.set_impl(&cb);

	sz n_dispatched = 0;

	defer catch if (!cb.got_done) cb.destroy()!!;

	while (self.errid == 0 && !cb.got_done) n_dispatched += self.dispatch()!;

	if (self.errid != 0) return DISPLAY_ERROR~;
	return n_dispatched;
}

<*
 Create a proxy from the parent/factory proxy using the interface. If version is
 not provided, the version of the parent is used.
*>
fn void? create_proxy(WcbProxy* parent, any proxy, WcbVersion version = 0)
{
	WcbProxy* p = (WcbProxy*)proxy;

	p.id = parent.display.objects.insert(proxy)!;
	p.version = version == 0 ? parent.version : version;
	p.display = parent.display;
}

<*
 Create a new proxy using the given id.
*>
fn void? instantiate_proxy(WcbProxy* parent, any proxy, WcbId id)
{
	WcbProxy* p = (WcbProxy*)proxy;

	parent.display.objects.insert_peer(id, proxy)!;
	p.id = id;
	p.version = parent.version;
	p.display = parent.display;
}

<*
 Destroy the proxy
*>
fn void? destroy_proxy(any proxy)
{
	WcbObject impl = (WcbObject)proxy;
	WcbProxy* p    = (WcbProxy*)proxy;

	// Don't destroy object immediately, turn it into a zombie and wait for
	// delete_id event.
	p.display.objects.replace(p.id, impl.get_interface())!;
	p.id = 0; // To catch uses of this object after it is destroyed
}

macro void? marshal_proxy(WcbProxy* proxy, WcbHalfWord opcode, ...)
{
	proxy.display.ct.write(proxy.id, opcode, ...$vaarg)!;
}

fn WcbId WcbProxy.get_id(&self) @inline
{
	return self.id;
}

fn WcbId WcbProxy.get_version(&self) @inline
{
	return self.version;
}

fn WcbDisplay* WcbProxy.get_display(&self) @inline
{
	return self.display;
}
