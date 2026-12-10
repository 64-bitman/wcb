module wcb::server;

import wcb::types;
import wcb::core;
import wcb::protocol::server::wayland;
import wcb::connection @public;
import wcb::table @public;
import wcb::ilist @public;
import wcb::array @public;
import libc;

alias WcbClientList @local = IList{WcbClient};

struct WcbServer
{
	Allocator allocator;

	Array{WcbGlobal*, uint, 0} globals;
	WcbClientList clients;
}

struct WcbGlobal
{
	WcbServer* server;
	WcbInterface* iface;

	uint name;
	uint version;
}

struct WcbClientInfo
{
	Pid_t pid;
	Uid_t uid;
	Gid_t gid;
}

typedef PrivClient (WlDisplayRequests, WlRegistryRequests) @local = inline WcbClient;

struct WcbClient
{
	WcbServer* server;
	WcbClientInfo info;

	WcbConnection ct;
	WcbTable objects;

	WlDisplay display;

	WcbClientList link;
}

struct WcbResource
{
	WcbId id;
	WcbVersion version;
	WcbClient* client;
}

fn void? PrivClient.sync(&self, WlDisplay* display, WlCallbackId id) @dynamic
{
	WlCallback callback;

	instantiate_resource(self, &callback, id, 1)!;
	callback.done(0)!;
	destroy_resource(&callback)!;
}

fn void? create_resource(WcbClient* client, any resource, WcbVersion version)
{
	WcbResource* r = (WcbResource*)resource;

	r.id = client.objects.insert(resource)!;
	r.version = version;
	r.client = client;
}

fn void? instantiate_resource(
	WcbClient* client,
	any resource,
	WcbId id,
	WcbVersion version
)
{
	WcbResource* r = (WcbResource*)resource;

	client.objects.insert_peer(id, resource)!;
	r.id = id;
	r.version = version;
	r.client = client;
}

fn void? destroy_resource(any resource)
{
	WcbObject impl = (WcbObject)resource;
	WcbResource* r = (WcbResource*)resource;

	r.client.objects.remove(r.id)!;
	// TODO: send out delete_id event
}

macro void? marshal_resource(WcbResource* resource, WcbHalfWord opcode, ...)
{
	resource.client.ct.write(resource.id, opcode, ...$vaarg)!;
}
