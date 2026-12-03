module wcb::types;

import libc;

// Wire types
alias WcbWord = uint;
alias WcbHalfWord = ushort;
alias WcbId = uint;
alias WcbVersion = uint;
typedef WcbFixed = uint;

enum WcbArgType
{
	INT,
	UINT,
	FIXED,
	STRING,
	OBJECT,
	NEW_ID,
	ARRAY,
	FD
}

union WcbArg
{
	int i;
	uint u;
	WcbFixed f;
	String s;
	void* o;
	WcbId n;
	char[] a;
	Fd h;
}

bitstruct WcbArgSignature : char
{
	WcbArgType type : 0..3;
	bool nullable : 4;
}

struct WcbMessageDesc
{
	// Name of message
	String name;

	// Minimum version of this message
	WcbVersion since;

	// Signature of arguments
	WcbArgSignature[] signature;

	// Interfaces of object/new_id arguments in "signature". Other types are
	// marked as null.
	WcbInterface*[] arg_interfaces;

	// Number of fd args in "signature"
	sz n_fd_args;
}

struct WcbInterface
{
	// Name of interface
	String name;

	// Version of interface
	WcbVersion version;

	WcbMessageDesc[] events;
	WcbMessageDesc[] requests;
}

interface WcbObject
{
	fn bool? dispatch(WcbHalfWord opcode, WcbArg[] args);
	fn WcbInterface* get_interface();
}
