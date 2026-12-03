module wcb::array <Type, LenType> @private;

struct Array
{
	Type* data;
	LenType length;
	LenType size;
	Allocator allocator;
}

fn void Array.init(&self, Allocator allocator) @inline
{
	self.data = null;
	self.length = 0;
	self.size = 0;
	self.allocator = allocator;
}

fn void Array.uninit(&self) @inline
{
	alloc::free(self.allocator, self.data);
}

<*
 @return? mem::INVALID_ALLOC_SIZE, alloc::realloc_array_try!
*>
fn void? Array.grow(&self, LenType n) @inline
{
	sz new_size = (sz)self.length + n;

	if (new_size > LenType::max) return mem::INVALID_ALLOC_SIZE~;
	if (new_size <= self.size) return;

	new_size = max(new_size, min((sz)self.size * 2, LenType::max));

	Type* new = alloc::realloc_array_try(
		self.allocator,
		self.data,
		Type,
		new_size
	)!;

	self.data = new;
	self.size = (LenType)new_size;
}

fn LenType Array.increment(&self, LenType n = 1) @inline
{
	LenType old = self.length;
	self.length += n;
	return old;
}

fn LenType Array.len(&self) @operator(len) @inline
{
	return self.length;
}

fn Type Array.item_at(&self, LenType index) @operator([]) @inline
{
	return self.data[index];
}

fn Type* Array.get_ref(&self, LenType index) @operator(&[]) @inline
{
	return &self.data[index];
}

fn void Array.set(&self, LenType index, Type value) @operator([]=) @inline
{
	self.data[index] = value;
}

struct Buffer
{
	inline Array array;
	LenType offset;
}

fn void Buffer.init(&self, Allocator allocator) @inline
{
	self.array.init(allocator);
	self.offset = 0;
}

fn void Buffer.uninit(&self)
{
	self.array.uninit();
}

fn Type[]? Buffer.array_view(&self, LenType size)
{
	if (catch err = self.array.grow(size)) return err~;

	LenType len = self.array.size - self.offset;

	return self.array.data[self.offset:len];
}

fn Type* Buffer.peek_data(&self, LenType len)
{
	if (len > self.array.len() - self.offset) return null;

	return self.array.get_ref(self.offset);
}

fn Type* Buffer.get_data(&self, LenType len)
{
	Type* data = self.peek_data(len);

	if (data == null) return null;

	self.offset += len;
	return data;
}

fn void Buffer.compact(&self)
{
	if (self.offset == 0) return;

	char* buf = (char*)self.array.data;

	mem::move(buf, buf + self.offset, self.array.len());
	self.offset = 0;
}
