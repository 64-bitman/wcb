module wcb::table @private;

import wcb @public;
import wcb::array @public;

excuse
{
	OBJECT_LIMIT_REACHED,
	INVALID_OBJECT_ID,
	OBJECT_DOES_NOT_EXIST
}

// Maximum number of objects per entity
const uint MAX_OBJECTS = 0x00f00000;

union WcbTableSlot @local
{
	// Bit 0 is 1 if slot is unoccupied, Bit 1 is a boolean flag (only used if
	// bit 0 is 0).
	void* ptr;
	uptr next_free;
}

struct WcbTable
{
	// The entity that "slots" represents
	WcbEntity entity;

	// Objects allocated by us
	Array{WcbTableSlot, uint} slots;
	// Objects allocated by the peer.
	Array{void*, uint} peer_objects;

	uint next_free; // Next free slot in "slots"
}

macro bool WcbTableSlot.is_free(&self)
{
	return (bool)(self.next_free & 1);
}

macro bool WcbTableSlot.get_flag(&self)
{
	return (bool)(self.next_free & 2);
}

macro void* WcbTableSlot.get_data(&self)
{
	return (void*)(self.next_free & ~((uptr)3));
}

fn void WcbTable.init(&self, WcbEntity entity, Allocator allocator)
{
	self.entity = entity;

	self.slots.init(allocator);
	self.peer_objects.init(allocator);

	self.next_free = 0; // Bottom two bits is unused
}

fn void WcbTable.uninit(&self)
{
	self.slots.uninit();
	self.peer_objects.uninit();
}

<*
 @param [&own] obj : "Object to insert"
 @return "Newly allocated id for object"
 @return? OBJECT_LIMIT_REACHED, Array{WcbTableSlot, uint}.grow!
*>
fn WcbId? WcbTable.insert(&self, void* obj)
{
	uint base = self.entity.base_id;
	uint i    = self.next_free >> 1;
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

		self.next_free = self.slots.len() << 1;
	}
	else
	{
		// Reuse slot
		slot = &self.slots[i];
		assert(slot.is_free());

		self.next_free = (uint)slot.next_free;
	}

	slot.ptr = obj;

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
 @param [&own] obj : "Peer created object"
 @return? INVALID_OBJECT_ID, Array{void*, uint}.grow!
*>
fn void? WcbTable.insert_peer(&self, WcbId id, void* obj)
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

	self.peer_objects[i] = obj;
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

		if (slot.is_free())
		{
			// Slot is empty
			return;
		}

		slot.next_free = (uptr)((self.next_free << 1) | 0x1);
		self.next_free = i << 1;
	}
	else
	{
		// Id was created by peer
		void** ptr = &self.peer_objects[i];

		*ptr = null;
	}
}

<*
 @param id : "Object id to lookup"
 @param [out] flag : "Boolean flag associated with object"
 @return? INVALID_OBJECT_ID
*>
fn void*? WcbTable.lookup(&self, WcbId id, bool* flag = null)
{
	WcbEntity id_entity = id_is_valid(id, self.entity, self)!;
	uint i              = id - id_entity.base_id;

	if (id_entity == self.entity)
	{
		WcbTableSlot* slot = &self.slots[i];

		if (slot.is_free()) return null;

		if (flag != null) *flag = slot.get_flag();
		return slot.get_data();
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
fn void? WcbTable.replace(&self, WcbId id, void* ptr, bool flag)
{
	WcbEntity id_entity = id_is_valid(id, self.entity, self)!;
	uint i              = id - id_entity.base_id;

	if (id_entity != self.entity) return INVALID_OBJECT_ID~;

	WcbTableSlot* slot = &self.slots[i];

	// Slot should be occupied
	if (slot.is_free()) return OBJECT_DOES_NOT_EXIST~;

	slot.ptr = ptr;
	slot.next_free |= (uptr)((uint)flag & 1) << 1;
}

macro void WcbTable.@iter(&self; @body(void* ptr, bool flag))
{
	foreach (&slot : self.slots)
	{
		if (slot.is_free()) continue;

		@body(slot.get_data(), slot.get_flag());
	}

	foreach (obj : self.peer_objects)
	{
		if (obj == null) continue;

		@body(obj, false);
	}
}
