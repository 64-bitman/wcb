module wcb::core;

const sz MESSAGE_MAX_LEN    = 4096;
const uint MESSAGE_MAX_ARGS = 20;
const uint MESSAGE_MAX_FDS  = 28; // Taken from libwayalnd

enum WcbMessageType : char (WcbMessageType other)
{
	EVENT   { REQUEST },
	REQUEST { EVENT },
}

enum WcbEntity : char (uint base_id, WcbMessageType incoming)
{
	CLIENT { 0x1, EVENT },
	SERVER { 0xff000000, REQUEST }
}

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
