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
	any o;
	any n;
	char[] a;
	Fd h;
}
