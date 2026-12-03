module wcb::table @private;

import wcb;
import wcb::array @public;

excuse
{
	OBJECT_LIMIT_REACHED,
	INVALID_OBJECT_ID,
	OBJECT_DOES_NOT_EXIST
}

// Maximum number of objects per entity
const uint MAX_OBJECTS @local = 0x00f00000;

struct WcbTableSlot @local
{
	any ptr;
	bitstruct info : uint
	{
		uint next_free : 0..29;
		bool flag : 30;
		bool is_free : 31;
	}
}

alias SlotArray @local = Array{WcbTableSlot, uint, 0};
alias PeerArray @local = Array{any, uint, 0};

struct WcbTable
{
	// The entity that "slots" represents
	WcbEntity entity;

	// Objects allocated by us
	SlotArray slots;
	// Objects allocated by the peer.
	PeerArray peer_objects;

	uint next_free; // Next free slot in "slots"
}

fn void WcbTable.init(&self, WcbEntity entity, Allocator allocator)
{
	self.entity = entity;

	self.slots.init(allocator);
	self.peer_objects.init(allocator);

	self.next_free = 0; // Bottom two bits is unused
}

fn void WcbTable.release(&self)
{
	self.slots.release();
	self.peer_objects.release();
}

<*
 @param ptr : "Any to insert"
 @return "Newly allocated id for object"
 @return? OBJECT_LIMIT_REACHED, SlotArray.grow!
*>
fn WcbId? WcbTable.insert(&self, any ptr)
{
	uint base = self.entity.base_id;
	uint i    = self.next_free;
	bool full = i == self.slots.len();

	if (full && self.slots.len() >= MAX_OBJECTS)
	{
		return OBJECT_LIMIT_REACHED~;
	}

	WcbTableSlot* slot;

	if (full)
	{
		// Must grow array
		self.slots.grow(1)!;
		slot = &self.slots[self.slots.increment()];

		self.next_free = self.slots.len();
	}
	else
	{
		// Reuse slot
		slot = &self.slots[i];
		assert(slot.info.is_free);

		self.next_free = slot.info.next_free;
	}

	slot.ptr = ptr;
	slot.info.is_free = false;

	return base + i;
}

<*
 @param id : "Id to check"
 @param entity : "Required entity type"
 @param table : "Table to use"
 @param new : "If id may be a new id"
 @return "Entity that this id was created by"
 @return? INVALID_OBJECT_ID
*>
fn WcbEntity? id_is_valid(
	WcbId id,
	WcbEntity entity,
	WcbTable* table,
	bool new = false
) @local
{
	if (id < WcbEntity.CLIENT.base_id
		|| id > WcbEntity.SERVER.base_id + MAX_OBJECTS)
	{
		return INVALID_OBJECT_ID~;
	}

	WcbEntity id_entity = id < WcbEntity.SERVER.base_id ? CLIENT : SERVER;

	// Check if id is within bounds
	if (id_entity == table.entity)
	{
		if (id - id_entity.base_id >= table.slots.len())
		{
			return INVALID_OBJECT_ID~;
		}
	}
	else
	{
		if (new)
		{
			// New objects can only have an id one greater than the current
			// highest id.
			if (id - id_entity.base_id > table.peer_objects.len())
			{
				return INVALID_OBJECT_ID~;
			}
		}
		else
		{
			if (id - id_entity.base_id >= table.peer_objects.len())
			{
				return INVALID_OBJECT_ID~;
			}
		}
	}

	return id_entity;
}

<*
 @param id : "Id of object"
 @param ptr : "Peer created object"
 @return? INVALID_OBJECT_ID, PeerArray.grow!
*>
fn void? WcbTable.insert_peer(&self, WcbId id, any ptr)
{
	WcbEntity id_entity = id_is_valid(id, self.entity, self, true)!;

	if (id_entity == self.entity) return INVALID_OBJECT_ID~;

	uint i = id - id_entity.base_id;

	if (i == self.peer_objects.len())
	{
		self.peer_objects.grow(1)!;
		self.peer_objects.increment();
	}
	else if (self.peer_objects[i] != null)
	{
		return INVALID_OBJECT_ID~;
	}

	self.peer_objects[i] = ptr;
}

<*
 @param id : "Object to remove"
 @return? id_is_valid!
*>
fn void? WcbTable.remove(&self, WcbId id)
{
	WcbEntity id_entity = id_is_valid(id, self.entity, self)!;
	uint i              = id - id_entity.base_id;

	if (id_entity == self.entity)
	{
		// Id was created by us
		WcbTableSlot* slot;

		slot = &self.slots[i];

		if (slot.info.is_free)
		{
			// Slot is empty
			return;
		}

		slot.info.next_free = self.next_free;
		slot.info.is_free = true;
		self.next_free = i;
	}
	else
	{
		// Id was created by peer
		any* ptr = &self.peer_objects[i];

		*ptr = null;
	}
}

<*
 @param id : "Object id to lookup"
 @param [out] flag : "Boolean flag associated with object"
 @return? INVALID_OBJECT_ID
*>
fn any? WcbTable.lookup(&self, WcbId id, bool* flag = null)
{
	WcbEntity id_entity = id_is_valid(id, self.entity, self)!;
	uint i              = id - id_entity.base_id;

	if (id_entity == self.entity)
	{
		WcbTableSlot* slot = &self.slots[i];

		if (slot.info.is_free) return null;

		if (flag != null) *flag = slot.info.flag;
		return slot.ptr;
	}
	else
	{
		if (flag != null) *flag = false;
		return self.peer_objects[i];
	}
}

<*
 @param id : "Object to replace"
 @param [&own] ptr : "Pointer to replace with"
 @param flag : "Boolean flag to set"
 @return? INVALID_OBJECT_ID, OBJECT_DOES_NOT_EXIST
*>
fn void? WcbTable.replace(&self, WcbId id, any ptr, bool flag)
{
	WcbEntity id_entity = id_is_valid(id, self.entity, self)!;
	uint i              = id - id_entity.base_id;

	if (id_entity != self.entity) return INVALID_OBJECT_ID~;

	WcbTableSlot* slot = &self.slots[i];

	// Slot should be occupied
	if (slot.info.is_free) return OBJECT_DOES_NOT_EXIST~;

	slot.ptr = ptr;
	slot.info.flag = flag;
	slot.info.is_free = false;
}

macro void WcbTable.@iter(&self; @body(any ptr, bool flag))
{
	foreach (&slot : self.slots)
	{
		if (slot.info.is_free) continue;

		@body(slot.ptr, slot.info.flag);
	}

	foreach (obj : self.peer_objects)
	{
		if (obj == null) continue;

		@body(obj, false);
	}
}
