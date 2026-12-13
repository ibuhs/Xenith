// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

#import "DiscoveryBridge.h"
#import "ChiakiSessionBridge.h"
#import "PyluxChiakiLog.h"
#include <chiaki/discoveryservice.h>
#include <chiaki/discovery.h>
#include <os/log.h>
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <poll.h>
#include <unistd.h>

static os_log_t s_disc_log;

// The pinned Chiaki library exports the response parser without a public declaration.
extern ChiakiErrorCode chiaki_discovery_srch_response_parse(ChiakiDiscoveryHost *response,
    struct sockaddr *addr, char *addr_buf, size_t addr_buf_size, char *buf, size_t buf_size);

// ---- PyluxDiscoveredHost ----

@interface PyluxDiscoveredHost ()
- (instancetype)initWithCHost:(ChiakiDiscoveryHost *)chost;
@end

@implementation PyluxDiscoveredHost

- (instancetype)initWithCHost:(ChiakiDiscoveryHost *)chost {
    self = [super init];
    if (self) {
        switch (chost->state) {
            case CHIAKI_DISCOVERY_HOST_STATE_READY: _state = PyluxDiscoveryHostStateReady; break;
            case CHIAKI_DISCOVERY_HOST_STATE_STANDBY: _state = PyluxDiscoveryHostStateStandby; break;
            default: _state = PyluxDiscoveryHostStateUnknown; break;
        }
        _hostAddr = chost->host_addr ? [NSString stringWithUTF8String:chost->host_addr] : nil;
        _systemVersion = chost->system_version ? [NSString stringWithUTF8String:chost->system_version] : nil;
        _hostName = chost->host_name ? [NSString stringWithUTF8String:chost->host_name] : nil;
        _hostType = chost->host_type ? [NSString stringWithUTF8String:chost->host_type] : nil;
        _hostId = chost->host_id ? [NSString stringWithUTF8String:chost->host_id] : nil;
        _runningAppTitleId = chost->running_app_titleid ? [NSString stringWithUTF8String:chost->running_app_titleid] : nil;
        _runningAppName = chost->running_app_name ? [NSString stringWithUTF8String:chost->running_app_name] : nil;
        _hostRequestPort = chost->host_request_port;
        _isPS5 = chiaki_discovery_host_is_ps5(chost);
    }
    return self;
}

@end

// ---- PyluxDiscoveryService ----

@interface PyluxDiscoveryService () {
    ChiakiDiscoveryService _service;
    ChiakiLog _log;
    BOOL _running;
}
@property (nonatomic, copy) PyluxDiscoveryCallback callback;
@end

static void discovery_log_cb(ChiakiLogLevel level, const char *msg, void *user) {
    (void)user;
    os_log_type_t type = OS_LOG_TYPE_DEFAULT;
    if (level == CHIAKI_LOG_ERROR) type = OS_LOG_TYPE_ERROR;
    else if (level == CHIAKI_LOG_DEBUG || level == CHIAKI_LOG_VERBOSE) type = OS_LOG_TYPE_DEBUG;
    os_log_with_type(s_disc_log, type, "[Discovery] %{private}s", msg ? msg : "");
}

static void discovery_service_cb(ChiakiDiscoveryHost *hosts, size_t hosts_count, void *user) {
    PyluxDiscoveryService *svc = (__bridge PyluxDiscoveryService *)user;
    NSMutableArray<PyluxDiscoveredHost *> *arr = [NSMutableArray arrayWithCapacity:hosts_count];
    for (size_t i = 0; i < hosts_count; i++) {
        [arr addObject:[[PyluxDiscoveredHost alloc] initWithCHost:&hosts[i]]];
    }
    NSArray *snapshot = [arr copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (svc.callback) {
            svc.callback(snapshot);
        }
    });
}

static BOOL is_local_network_address(uint32_t address) {
    return (address & 0xff000000) == 0x0a000000
        || (address & 0xfff00000) == 0xac100000
        || (address & 0xffff0000) == 0xc0a80000
        || (address & 0xffff0000) == 0xa9fe0000;
}

static void discover_consoles_on_interface(const struct sockaddr_in *localAddr, uint32_t mask,
    NSMutableDictionary<NSString *, PyluxDiscoveredHost *> *hosts) {
    int fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (fd < 0)
        return;
    if (bind(fd, (const struct sockaddr *)localAddr, sizeof(*localAddr)) != 0) {
        close(fd);
        return;
    }

    // Limit requests to at most 254 peers, even on networks with a larger subnet.
    uint32_t localIP = ntohl(localAddr->sin_addr.s_addr);
    uint32_t broadcast = localIP | ~mask;
    uint32_t searchMask = MAX(mask, 0xffffff00);
    uint32_t searchBase = localIP & searchMask;
    uint32_t first = searchBase + 1;
    uint32_t end = MIN(broadcast, searchBase | ~searchMask);
    if (first >= end) {
        close(fd);
        return;
    }

    struct {
        uint16_t port;
        char *version;
    } protocols[] = {
        {CHIAKI_DISCOVERY_PORT_PS5, CHIAKI_DISCOVERY_PROTOCOL_VERSION_PS5},
        {CHIAKI_DISCOVERY_PORT_PS4, CHIAKI_DISCOVERY_PROTOCOL_VERSION_PS4},
    };
    struct sockaddr_in destination = {
        .sin_len = sizeof(destination), .sin_family = AF_INET,
    };
    for (size_t i = 0; i < sizeof(protocols) / sizeof(protocols[0]); i++) {
        ChiakiDiscoveryPacket request = {
            .cmd = CHIAKI_DISCOVERY_CMD_SRCH,
            .protocol_version = protocols[i].version,
        };
        char packet[128];
        int length = chiaki_discovery_packet_fmt(packet, sizeof(packet), &request);
        if (length < 0 || (size_t)length >= sizeof(packet))
            continue;
        destination.sin_port = htons(protocols[i].port);
        for (uint32_t ip = first; ip < end; ip++) {
            if (ip == localIP)
                continue;
            destination.sin_addr.s_addr = htonl(ip);
            sendto(fd, packet, (size_t)length + 1, MSG_DONTWAIT,
                (const struct sockaddr *)&destination, sizeof(destination));
        }
    }

    struct pollfd wait = {.fd = fd, .events = POLLIN};
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 1.0;
    while (hosts.count < 16) {
        int timeout = (int)((deadline - NSProcessInfo.processInfo.systemUptime) * 1000);
        if (timeout <= 0 || poll(&wait, 1, timeout) != 1 || !(wait.revents & POLLIN))
            break;
        struct sockaddr_in sender = {0};
        socklen_t senderLength = sizeof(sender);
        char packet[2048];
        ssize_t length = recvfrom(fd, packet, sizeof(packet) - 1, MSG_DONTWAIT,
            (struct sockaddr *)&sender, &senderLength);
        uint32_t ip = ntohl(sender.sin_addr.s_addr);
        if (length <= 0 || sender.sin_family != AF_INET || ip < first || ip >= end || ip == localIP)
            continue;
        packet[length] = '\0';
        ChiakiDiscoveryHost response;
        char address[INET_ADDRSTRLEN];
        if (chiaki_discovery_srch_response_parse(&response, (struct sockaddr *)&sender,
            address, sizeof(address), packet, (size_t)length) != CHIAKI_ERR_SUCCESS)
            continue;
        if (response.state == CHIAKI_DISCOVERY_HOST_STATE_UNKNOWN || !response.host_id
            || !response.device_discovery_protocol_version)
            continue;
        const char *version = response.device_discovery_protocol_version;
        if (strcmp(version, CHIAKI_DISCOVERY_PROTOCOL_VERSION_PS4) != 0
            && strcmp(version, CHIAKI_DISCOVERY_PROTOCOL_VERSION_PS5) != 0)
            continue;
        PyluxDiscoveredHost *host = [[PyluxDiscoveredHost alloc] initWithCHost:&response];
        if (host.hostAddr.length && host.hostId.length)
            hosts[host.hostAddr] = host;
    }
    close(fd);
}

@implementation PyluxDiscoveryService

+ (void)initialize {
    if (self == [PyluxDiscoveryService class]) {
        s_disc_log = os_log_create("com.pylux.stream", "Discovery");
    }
}

- (instancetype)initWithCallback:(PyluxDiscoveryCallback)callback {
    self = [super init];
    if (self) {
        _callback = callback;
        _running = NO;
        
        chiaki_session_bridge_init();
        pylux_chiaki_log_init(&_log, discovery_log_cb, NULL);
        
        // Setup broadcast address (255.255.255.255:987 for PS4, :9302 for PS5)
        // We'll use the generic broadcast that catches both
        struct sockaddr_in addr;
        memset(&addr, 0, sizeof(addr));
        addr.sin_family = AF_INET;
        addr.sin_port = htons(CHIAKI_DISCOVERY_PORT_PS4);
        addr.sin_addr.s_addr = INADDR_BROADCAST;
        
        ChiakiDiscoveryServiceOptions opts;
        memset(&opts, 0, sizeof(opts));
        opts.hosts_max = 16;
        opts.host_drop_pings = 3;
        opts.ping_ms = 500;
        opts.ping_initial_ms = 500;
        opts.send_addr = (struct sockaddr_storage *)&addr;
        opts.send_addr_size = sizeof(addr);
        opts.broadcast_addrs = NULL;
        opts.broadcast_num = 0;
        opts.send_host = "255.255.255.255";
        opts.cb = discovery_service_cb;
        opts.cb_user = (__bridge void *)self;
        
        ChiakiErrorCode err = chiaki_discovery_service_init(&_service, &opts, &_log);
        if (err == CHIAKI_ERR_SUCCESS) {
            _running = YES;
            os_log(s_disc_log, "Discovery service started");
        } else {
            os_log_error(s_disc_log, "Failed to start discovery service: %d", (int)err);
        }
    }
    return self;
}

- (void)shutdown {
    if (_running) {
        chiaki_discovery_service_fini(&_service);
        _running = NO;
        os_log(s_disc_log, "Discovery service stopped");
    }
}

- (void)dealloc {
    [self shutdown];
}

+ (NSArray<PyluxDiscoveredHost *> *)nearbyConsoles {
    struct ifaddrs *interfaces = NULL;
    if (getifaddrs(&interfaces) != 0)
        return @[];

    NSMutableDictionary<NSString *, PyluxDiscoveredHost *> *hosts = [NSMutableDictionary new];
    NSMutableSet<NSNumber *> *networks = [NSMutableSet new];
    for (struct ifaddrs *it = interfaces; it && networks.count < 2; it = it->ifa_next) {
        if (!it->ifa_addr || !it->ifa_netmask || it->ifa_addr->sa_family != AF_INET)
            continue;
        unsigned required = IFF_UP | IFF_RUNNING | IFF_BROADCAST;
        if ((it->ifa_flags & required) != required || (it->ifa_flags & (IFF_LOOPBACK | IFF_POINTOPOINT)))
            continue;

        struct sockaddr_in address = *(const struct sockaddr_in *)it->ifa_addr;
        uint32_t ip = ntohl(address.sin_addr.s_addr);
        uint32_t mask = ntohl(((const struct sockaddr_in *)it->ifa_netmask)->sin_addr.s_addr);
        if (!mask || !is_local_network_address(ip))
            continue;
        NSNumber *network = @(ip & MAX(mask, 0xffffff00));
        if ([networks containsObject:network])
            continue;
        [networks addObject:network];
        discover_consoles_on_interface(&address, mask, hosts);
    }
    freeifaddrs(interfaces);
    return hosts.allValues;
}

+ (void)wakeupHost:(NSString *)host credential:(uint64_t)credential ps5:(BOOL)ps5 {
    static ChiakiLog wakeup_log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        wakeup_log = (ChiakiLog){0};
        pylux_chiaki_log_init(&wakeup_log, discovery_log_cb, NULL);
    });
    chiaki_discovery_wakeup(&wakeup_log, NULL, host.UTF8String, credential, ps5);
}

@end
