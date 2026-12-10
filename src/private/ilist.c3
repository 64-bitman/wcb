module wcb::ilist <Type> @private;

struct IList
{
	IList* next;
	IList* prev;
}

fn void IList.init(&self) @inline
{
	self.next = self;
	self.prev = self;
}

fn void IList.insert(&self, IList{Type}* after) @inline
{
	after.prev = self;
	after.next = self.next;
	self.next = after;
	after.next.prev = after;
}

fn void IList.remove(&self) @inline
{
	self.next.prev = self.prev;
	self.prev.next = self.next;
	self.next = null;
	self.prev = null;
}

fn bool IList.is_empty(&self) @inline
{
	return self.prev == self.next;
}

macro IList.@container(&self, #field)
{
	var $off = $reflect(Type.$eval($stringify(#field))).offset;
	return (Type*)((char*)self - $off);
}

macro IList.@iter(&self, #field; @body(Type* ptr, bool* stop))
{
	IList* cur = self.next;

	while (cur != self)
	{
		IList* next = cur.next;
		bool stop   = false;

		@body(cur.@container(#field), &stop);

		if (stop) break;
		cur = next;
	}
}
