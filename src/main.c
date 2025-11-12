/* If period at end of XAUTHORITY filename, then the number
 * after the period is the screen number, which we otherwise assume
 * is 0, before colon is hostname */
#include <stdlib.h>
#include <stdio.h>
#include <errno.h>
#include <sys/socket.h>
#include <fcntl.h>
#include <sys/un.h>
#include <unistd.h>
#include <X11/Xauth.h>
#include <inttypes.h>
#include <sys/stat.h>
#include <sys/fstatat.h>
/*#define USEXDMAUTH Don't use this as not supporting it now 
 * although I should at some point along with regular
 * UNIX socket and then TCP */
#define UINT_LONG_MAX_LEN 10
/* `sockaddr_un.sun_path' typical size usually ranges between 92 and 108 */
#define INITIAL_SOCKNAME_SLACK 108
#define XCB_QUEUE_BUFFER_SIZE 16384
#define X_PROTOCOL 11
#define X_PROTOCOL_REVISION 0
#define XCB_PAD(i) (-(i) & 3)

typedef struct node {
    struct node *next;
    uint64_t key;
    void *data;
} node;

struct _xcb_map {
    node *head;
    node **tail;
};

enum workarounds {
    WORKAROUND_NONE,
    WORKAROUND_GLX_GET_FB_CONFIGS_BUG,
    WORKAROUND_EXTERNAL_SOCKET_OWNER
};

typedef struct pending_reply {
    uint64_t first_request;
    uint64_t last_request;
    enum workarounds workaround;
    int flags;
    struct pending_reply *next;
} pending_reply;

typedef struct {
     uint8_t   response_type;
     uint8_t  pad0;
     uint16_t sequence;
     uint32_t pad[7];
     uint32_t full_sequence;
} xcb_generic_event_t;

struct event_list {
    xcb_generic_event_t *event;
    struct event_list *next;
};

struct reply_list {
    void *reply;
    struct reply_list *next;
};

/* This has a reply linked list and an event linked list */
struct _xcb_in {
    int reading;

    char queue[4096];
    int queue_len;

    uint64_t request_expected;
    uint64_t request_read;
    uint64_t request_completed;

    struct reply_list *current_reply;
    struct reply_list **current_reply_tail; /* !TODO tail */
    ;_xcb_map replies; /* head and tail of hash map single linked list */

    struct event_list *events;
    struct event_list **events_tail; /*!TODO tail */
    /*
    struct reader_list *readers;
    struct special_list *special_waiters;
    */
    struct pending_reply *pending_replies;

    struct pending_reply **pending_replies_tail; /*!TODO tail */

    /* If something has a tail, that means it is part of a hashmap or linked list *
       current_reply points to an element in a singly linked list of pointers to structs
       events points to an element in a singly linked list of pointers to structs
       and pending_replies points to a replies linked list */

    /*
    struct xcb_special_event *special_events;
    */
};

enum lazy_reply_tag
{
    LAZY_NONE = 0,
    LAZY_COOKIE,
    LAZY_FORCED
};

typedef struct xcb_big_requests_enable_cookie_t {
	unsigned int sequence;
} xcb_big_requests_enable_cookie_t;

typedef struct _xcb_out {
	/*
    pthread_cond_t cond;
    */
    int writing;

    /*
    pthread_cond_t socket_cond;
    */
    void (*return_socket)(void *closure);
    void *socket_closure;
    int socket_moving;

    char queue[XCB_QUEUE_BUFFER_SIZE]; 
    int queue_len;

    uint64_t request;
    uint64_t request_written;
    uint64_t request_expected_written;
    uint64_t total_written;

    /*
    pthread_mutex_t reqlenlock;
    */
    enum lazy_reply_tag maximum_request_length_tag; 
    union {
        xcb_big_requests_enable_cookie_t cookie; 
        uint32_t value;
    } maximum_request_length;
    /*
#if HAVE_SENDMSG
    _xcb_fd out_fd;
#endif
*/
} _xcb_out;


void
error_exit(char *error_str)
{
	fprintf(stderr,"%s\n", error_str);
	exit(EXIT_FAILURE);
}

void
sys_error_exit(char *error_str)
{
	perror(error_str);
	exit(EXIT_FAILURE);
}

struct xcb_setup_request_t {
    uint8_t  byte_order;
    uint8_t  pad0;
    uint16_t protocol_major_version;
    uint16_t protocol_minor_version;
    uint16_t authorization_protocol_name_len;
    uint16_t authorization_protocol_data_len;
    uint8_t  pad1[2];
};

int
main(void)
{
	/* Init variables */
	char *display_name;
	char *xauth_filename;
	struct _xcb_in in = {0};
	struct _xcb_out out = {0};
	struct xcb_setup_request_t out_setup_request;
	struct iovec parts[6] = {0};
	int count = 0;
	char pad[3] = {0};
	FILE *xauth_file;
	unsigned long display_number;
	uint16_t endian_test;
	char *endptr;
	int errno, main_socket, max_name_length, length_printed;
	int retval_int;
	int flags;
	struct sockaddr_un address = {0};
	struct sockaddr sockname = {0};
	const char socket_name[] = "/tmp/.X11-unix/X";
	socklen_t addrlen;
	Xauth *authptr = 0;
	socklen_t socklen;
	char hostnamebuf[256];
	char dispbuf[40] = {0};
	const char xdm_authorization[] = "XDM-AUTHORIZATION-1";
	const char mit_magic_cookie[] = "MIT-MAGIC-COOKIE-1";
	const char *authnames[] = {
#ifdef USEXDMAUTH
		xdm_authorization,
#endif
		mit_magic_cookie,
	};
	int authnameslen[] = {
#ifdef USEXDMAUTH
		sizeof(xdm_authorization) - 1,
#endif
		sizeof(mit_magic_cookie) - 1,
	};
	struct authinfo_struct {
		int namelen;
		char name[sizeof(xdm_authorization)];
		int datalen;
		char data[sizeof(unsigned short)];
	};
	struct authinfo_struct authinfo = {0};

    printf("size of kstat: %zu", sizeof(struct kstat));

	/* Get display name from DISPLAY environment variable */
	if(!(display_name = getenv("DISPLAY")))
		error_exit("No DISPLAY environment variable set\n"
			   "Please set the variable to :<display-number>");

	if(!(xauth_filename = getenv("XAUTHORITY")))
		error_exit("No XAUTHORITY environment variable set\n"
			   "Please set the variable to XAUTHORITY file path");

	/* Get display number from display name */
	if(*display_name != ':')	
		error_exit("DISPLAY environment variable" 
		       	   " must begin with ':'\nPlease set the variable"
		           " to :<display-number>");
	++display_name;
	if(*display_name < '0' || *display_name > '9')
		error_exit("Invalid characters after ':'\nIt must a be number"
			   " with no whitespace or sign"
			   " ':'"); 
	errno = 0;
	display_number = strtoul(display_name, &endptr, 10);
	if(display_name == endptr || *endptr != 0 || errno == ERANGE)
		error_exit("Invalid characters after ':', must only be a"
			   " number after ':'"); 
	--display_name;

	/*printf("Display name is \"%s\"\n", display_name);
	printf("Display number is %lu\n", display_number); */

	/* Set up abstract UNIX socket address */
	address.sun_family = AF_UNIX;
	max_name_length = 1 + sizeof(socket_name) - 1 + UINT_LONG_MAX_LEN + 1;
		       /* ^ 0 byte for abstract socket */
	if(max_name_length > sizeof(address.sun_path))
		error_exit("max name name length for UNIX socket exceeds" 
			   "buffer size used in un.h UNIX socket structure`, exiting...");
	/* sprintf doesn't count trailing null character it always appends */
	length_printed = sprintf(address.sun_path, "%c%s%lu", \
			              0, socket_name, display_number);
	if(length_printed < 0 || length_printed + 1 > sizeof(address.sun_path))
		error_exit("Error with sprintf()");

	/* Create UNIX socket */
	if((main_socket = socket(AF_UNIX, SOCK_STREAM,  0)) == -1)
		sys_error_exit("Error with socket()");

	/* Connect to the abstract UNIX socket address */
	addrlen = offsetof(struct sockaddr_un, sun_path) + length_printed; 
	if(connect(main_socket, (struct sockaddr *)&address, addrlen) == -1) {
		close(main_socket);
		sys_error_exit("Error with connect()");
	}

	if(gethostname(hostnamebuf,sizeof(hostnamebuf)) == -1)
		sys_error_exit("Error with gethostname()");
	printf("hostname: %s\n",hostnamebuf);
	/*printf("digits of display number: %hu\n",get_digits(display_number));*/

	/*printf("strlen: %zu\n",strlen(hostnamebuf));*/
	length_printed = sprintf(dispbuf,"%lu",display_number);
	if(!length_printed || length_printed + 1 > sizeof(dispbuf))
		error_exit("Error with sprintf()");

	if(!(xauth_file = fopen(xauth_filename,"rb")))
		sys_error_exit("Error with fopen()");

	authptr = XauGetBestAuthByAddr(FamilyLocal, (unsigned short)strlen(hostnamebuf), \
			               hostnamebuf, length_printed, dispbuf, \
				       sizeof(authnames) / sizeof(char *), \
				       (char **)authnames, authnameslen);
	if(!authptr)
		error_exit("Can't find good auth data");

	if(authptr->name_length > sizeof(xdm_authorization))
		error_exit("authorization name is too long");
	if(!(authptr->name_length))
		error_exit("authorization name is 0 size");

	/* Copy authetication type (name) */
	memcpy(authinfo.name, authptr->name, authptr->name_length);
	authinfo.namelen = authptr->name_length;
	if(!authinfo.namelen)
		error_exit("Connection to X server failed: No peer name");
	printf("authinfo name: %s\n",authinfo.name);

	/* Get peer name 
	socklen = sizeof(struct sockaddr) + INITIAL_SOCKNAME_SLACK;
	retval_int = getpeername(main_socket, &sockname, &socklen);
	if(retval_int ==  -1)
		error_exit("getsockname() failed");
	printf("sockname: %s\n",((struct sockaddr_un *)&sockname)->sun_path + 1); 
	*/

	if(strncmp(authinfo.name, mit_magic_cookie, sizeof(mit_magic_cookie) - 1))
		error_exit("incorrect authentication type, should be MIT-MAGIC-COOKIE-1");

	/* Copy authentication data */
	memcpy(authinfo.data, authptr->data, authptr->data_length);
	authinfo.datalen = authptr->data_length;
	if(!authinfo.datalen)
		error_exit("No authentication data recovered from XAUTHORITY file");

	XauDisposeAuth(authptr);

	/* Set socket as non-blocking */
	flags = fcntl(main_socket, F_GETFL, 0);
	if(flags == -1)
		error_exit("Error with fcntl()");
	flags |= O_NONBLOC;
	if(fcntl(main_socket, F_SETFL, flags) == -1) 
		error_exit("Error with fcntl()");
	if(fcntl(main_socket, F_SETFD, FD_CLOEXEC) == -1) 
		error_exit("Error with fcntl()");

	/*TODO completely uncessary, already 0 */
	in.reading = 0;
	in.queue_len = 0;
	in.request_read = 0;
	in.request_completed = 0;
	in.replies.head = 0;
	in.replies.tail = &replies.head;
	out.return_socket = 0;
	out.socket_closure = 0;
	out.socket_moving = 0;
	out.writing = 0;
	out.queue_len = 0;
	out.request = 0;
	out.request_written = 0;
	out.request_expected_written = 0;

	out.maximum_request_length_tag = LAZY_NONE;

	/* set endianness */
        /* 0x42 is big endian, 0x6c is little endian */
        endian_test = 0xBEEF;
        if(((unsigned char *)&endian_test)[0] == 0xEF) {
                out_setup_request.byte_order = 0x6c;
        } else {
                out_setup_request.byte_order = 0x42;
        }
        out_setup_request.protocol_major_version = X_PROTOCOL;
        out_setup_request.protocol_minor_version = X_PROTOCOL_REVISION;
        out_setup_request.authorization_protocol_name_len = 0;
        out_setup_request.authorization_protocol_data_len = 0;

	/* Construct what to first send to X server ----------------------- */
	/* 1 the setup request struct */
	parts[count].iov_len = sizeof(xcb_setup_request_t);
	parts[count].iov_base = &out_setup_request;
	/* Pad prior till multiple of 4 bytes */
	parts[++count].iov_len = XCB_PAD(sizeof(xcb_setup_request_t));
	parts[count].iov_base = (char *)pad;

	/* 2 the "MIT-MAGIC-COOKIE-1" string */
	parts[++count].iov_len = out_setup_request.authorization_protocol_name_len = authinfo.namelen;
	parts[count].iov_base = authinfo.name;
	/* Pad prior till multiple of 4 bytes */
	parts[++count].iov_len = XCB_PAD(sizeof(xcb_setup_request_t));
	parts[count].iov_base = (char *)pad;

	/* 3 The data in XAUTHORITY file */
	parts[++count].iov_len = out_setup_request.authorization_protocol_data_len = authinfo.datalen;
	parts[count].iov_base = authinfo.data;
	/* Pad prior till multiple of 4 bytes */
	parts[++count].iov_len = XCB_PAD(sizeof(xcb_setup_request_t));
	parts[count].iov_base = (char *)pad;
	++count;
	
	/* ----------------------------------------------- */


	/*printf("Connected to X11 server and sleeping for 5 seconds\n");*/
	usleep(5000000);

	/* Close socket */
	close(main_socket);
		
	printf("closing...\n");
	return 0;
}
