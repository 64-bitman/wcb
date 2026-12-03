module wcb::test::table @test;

import wcb;
import wcb::table @public;

struct TestObject @local
{
	WcbId id;
}

// Test manipulating objects created by us
fn void test_host()
{
	WcbTable table;

	table.init(CLIENT, mem);
	defer table.release();

	TestObject obj1, obj2;
	WcbId id1, id2;

	id1 = table.insert(&obj1)!!;
	test::eq((TestObject*)table.lookup(id1)!!, &obj1);

	id2 = table.insert(&obj2)!!;
	test::eq((TestObject*)table.lookup(id2)!!, &obj2);

	// Remove object
	table.remove(id1)!!;
	test::eq((TestObject*)table.lookup(id1)!!, null);

	table.remove(id1)!!; // No-op
	test::eq((TestObject*)table.lookup(id2)!!, &obj2);

	// Invalid ids
	test::@error(table.remove(100), table::INVALID_OBJECT_ID);
	test::@error(table.lookup(0), table::INVALID_OBJECT_ID);
}

// Test manipulating objects created by peer
fn void test_peer()
{
	WcbTable table;

	table.init(CLIENT, mem);
	defer table.release();

	TestObject obj1, obj2, invalid_obj;

	obj1.id = WcbEntity.SERVER.base_id;
	obj2.id = WcbEntity.SERVER.base_id + 1;
	invalid_obj.id = WcbEntity.SERVER.base_id + 100;

	table.insert_peer(obj1.id, &obj1)!!;
	test::eq((TestObject*)table.lookup(obj1.id)!!, &obj1);
	table.insert_peer(obj2.id, &obj2)!!;
	test::eq((TestObject*)table.lookup(obj1.id)!!, &obj1);
	test::eq((TestObject*)table.lookup(obj2.id)!!, &obj2);

	test::@error(table.insert_peer(obj1.id, &obj2), table::INVALID_OBJECT_ID);
	test::@error(table.insert_peer(obj2.id, &obj2), table::INVALID_OBJECT_ID);

	table.remove(obj1.id)!!;
	table.remove(obj1.id)!!; // No-op
	test::eq(table.lookup(obj1.id)!!, null);

	table.insert_peer(obj1.id, &obj1)!!;
}
