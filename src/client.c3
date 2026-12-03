module wcb::client;

import wcb;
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

fn void? PrivDisplay.error(&self, WcbId id, uint code, String msg) @dynamic
{
	String old;
	if (self.errid != 0) old = self.errmsg;
	defer try old.free(self.allocator);

	self.errmsg = msg.copy_try(self.allocator)!;
	self.errid = id;
	self.errcode = code;
}

fn void? PrivDisplay.delete_id(&self, uint id) @dynamic
{
	self.objects.remove(id)!;
}

<*
 Create proxies for all new_id arguments and update the argument list.
*>
fn void? create_proxies(
	WcbDisplay* display,
	WcbProxy* parent,
	WcbMessageDesc* desc,
	WcbArg[] args
) @local
{
	foreach (arg_idx, WcbArgSignature sig : desc.signature)
	{
		if (sig.type != NEW_ID) continue;

		WcbInterface* obj_iface = desc.arg_interfaces[arg_idx];

		WcbProxy* proxy = alloc::malloc_try(
			display.allocator,
			obj_iface.type.size
		)!;

		proxy.id = args[arg_idx].n;
		proxy.version = parent.version;
		proxy.display = display;

		any obj = any_make(proxy, obj_iface.type);

		if (catch err = display.objects.insert_peer(proxy.id, obj))
		{
			alloc::free(display.allocator, proxy);
			return err~;
		}

		args[arg_idx].o = obj;
	}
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
			create_proxies(self, (WcbProxy*)lookup, desc, args)!;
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

typedef WcbCallback (WlCallbackEvents) @local = inline bool;

fn void? WcbCallback.done(&self, uint data @unused) @dynamic
{
	*self = (WcbCallback)true;
}

<*
 Do a roundtrip on the display and block. This internally calls wl_display.sync
 and waits for the wl_callback.done event. Returns number of events dispatched
 in total.
*>
fn sz? WcbDisplay.roundtrip(&self)
{
	if (self.errid != 0) return DISPLAY_ERROR~;

	WcbCallback done = (WcbCallback)false;

	WlCallback* callback = self.display.sync()!;

	callback.set_impl(&done);

	sz n_dispatched = 0;

	defer catch if (!done) callback.destroy()!!;

	while (self.errid == 0 && !done) n_dispatched += self.dispatch()!;

	if (self.errid != 0) return DISPLAY_ERROR~;
	return n_dispatched;
}

<*
 Create a proxy from the parent/factory proxy using the interface. If version is
 not provided, the version of the parent is used.
*>
fn any? create_proxy(
	WcbProxy* parent,
	WcbInterface* iface,
	WcbVersion version = 0
)
{
	WcbProxy* proxy = alloc::malloc_try(
		parent.display.allocator,
		iface.type.size
	)!;
	defer catch alloc::free(parent.display.allocator, proxy);

	any obj = any_make(proxy, iface.type);
	proxy.id = parent.display.objects.insert(obj)!;
	proxy.version = version == 0 ? parent.version : version;
	proxy.display - parent.display;

	return any_make(proxy, iface.type);
}

<*
 Destroy a proxy, this will make it a zombie if "iface" is nonnull.

 @param iface : "The interface of the proxy"
*>
fn void? WcbProxy.destroy(&self, WcbInterface* iface = null) @inline
{
	assert(self.id != 1); // Can't destroy display normally
	defer alloc::free(self.display.allocator, self);

	if (iface == null)
	{
		self.display.objects.remove(self.id)!;
	}
	else
	{
		self.display.objects.replace(self.id, iface)!;
	}
}

macro void? WcbProxy.marshal(&self, WcbHalfWord opcode, ...)
{
	self.display.ct.write(self.id, opcode, ...$vaarg)!;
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
