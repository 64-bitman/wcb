module wcb::types;

import wcb;
import std::math;
import libc;

excuse
{
	INVALID_OPCODE
}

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
	any o;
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

	// Message descriptions
	WcbMessageDesc[] events;
	WcbMessageDesc[] requests;

	// The typeid of the specific object type used
	typeid type;
}

interface WcbObject
{
	fn bool? dispatch(WcbHalfWord opcode, WcbArg[] args);
	fn WcbInterface* get_interface();
}

<*
 @param opcode : "Opcode of message to lookup"
 @param type : "Type of message"
 @return "Message description object"
 @return? INVALID_OPCODE
*>
fn WcbMessageDesc*? WcbInterface.get_message(
	&self,
	WcbHalfWord opcode,
	WcbMessageType type
) @inline
{
	WcbMessageDesc[] descs = type == EVENT ? self.events : self.requests;
	if (opcode >= descs.len) return INVALID_OPCODE~;

	return &descs[opcode];
}

<*
 @param [&inout] other : "Other interface to compare to"
 @return "If both interfaces are the same"
*>
fn bool WcbInterface.equal(&self, WcbInterface* other) @inline
{
	if (other == null) return false;
	return self == other || self.name == other.name;
}

<* Convert a fixed point to a double *>
fn double WcbFixed.to_double(self) @inline
{
	return (double)self / 256.0;
}

<* Get a fixed point from a double *>
fn WcbFixed double.to_fixed(self) @inline
{
	return (WcbFixed)math::nearbyint(self * 256.0);
}
