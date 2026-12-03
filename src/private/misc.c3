module wcb::misc @private;

fn String? String.copy_try(self, Allocator allocator)
{
	sz len    = self.len;
	char* str = alloc::malloc_try(allocator, len + 1)!;
	mem::copy(str, self.ptr, len);
	str[len] = '\0';
	return (String)str[:len];
}
