module wcb::array <Type, LenType, ALIGNMENT> @private;

struct Array
{
	Type* data @align(ALIGNMENT == 0 ? Type::alignment : ALIGNMENT);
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

fn void Array.release(&self) @inline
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

fn void? Array.append(&self, Type val) @inline
{
	self.grow(1)!;
	self.data[self.increment(1)] = val;
}

fn void? Array.concat(&self, Type[] arr) @inline
{
	self.grow(arr.len)!;
	mem::copy(self.data + self.increment(arr.len), arr.ptr, arr.len);
}

fn LenType Array.increment(&self, LenType n = 1) @inline
{
	LenType old = self.length;
	self.length += n;
	return old;
}

fn void Array.decrement(&self, LenType n = 1) @inline
{
	self.length -= n;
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

fn Type[] Array.slice_view(&self) @inline
{
	return self.data[:self.len()];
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

fn void Buffer.release(&self)
{
	self.array.release();
}

fn Type[]? Buffer.array_view(&self, LenType size)
{
	if (catch err = self.array.grow(size)) return err~;

	return self.array.data[self.offset:size];
}

fn Type* Buffer.peek_data(&self, LenType len)
{
	if (len > self.array.len()) return null;

	return self.array.get_ref(self.offset);
}

fn void Buffer.advance(&self, LenType len)
{
	self.offset += len;
	self.array.decrement(len);
}

fn Type* Buffer.get_data(&self, LenType len)
{
	Type* data = self.peek_data(len);

	if (data == null) return null;

	self.advance(len);
	return data;
}

fn void Buffer.compact(&self)
{
	if (self.offset == 0) return;

	char* buf = (char*)self.array.data;

	mem::move(buf, buf + self.offset, self.array.len());
	self.offset = 0;
}
