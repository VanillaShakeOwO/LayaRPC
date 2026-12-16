#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>
#import <Security/Security.h>
#import <ImageIO/ImageIO.h>
#import <CommonCrypto/CommonDigest.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSString *const kLRPCConfigKey = @"lrpc_config_v2";
static NSString *const kLRPCArtCacheKey = @"lrpc_art_cache_v1";

static NSString *LRPCSha256Hex(NSString *input) {
    NSData *data = [(input ?: @"") dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return hex;
}

static NSString *LRPCNorm(NSString *s) {
    NSString *folded = [(s ?: @"") stringByFoldingWithOptions:(NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch)
                                                     locale:nil];
    NSArray<NSString *> *parts = [folded componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSMutableArray<NSString *> *nonEmpty = [NSMutableArray array];
    for (NSString *p in parts) {
        if (p.length > 0) [nonEmpty addObject:p];
    }
    return [nonEmpty componentsJoinedByString:@" "];
}

static NSString *KCGet(NSString *account) {
    NSDictionary *q = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: @"LayaRPC",
        (__bridge id)kSecAttrAccount: account,
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne
    };
    CFTypeRef out = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)q, &out) != errSecSuccess || !out) return @"";
    NSData *d = CFBridgingRelease(out);
    NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    return s ?: @"";
}

static void KCSet(NSString *account, NSString *value) {
    NSDictionary *base = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: @"LayaRPC",
        (__bridge id)kSecAttrAccount: account
    };
    SecItemDelete((__bridge CFDictionaryRef)base);
    NSString *clean = [(value ?: @"") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!clean.length) return;
    NSMutableDictionary *add = [base mutableCopy];
    add[(__bridge id)kSecValueData] = [clean dataUsingEncoding:NSUTF8StringEncoding];
    add[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlock;
    SecItemAdd((__bridge CFDictionaryRef)add, NULL);
}

@interface LRPCSettings : NSObject
@property BOOL enabled;
@property BOOL showArtwork;
@property BOOL showTimestamps;
@property BOOL showSmallBadge;
@property BOOL animatedArtworkEnabled;
@property BOOL animatedArtworkFallbackToStatic;
@property BOOL motionAutoEnabled;
@property BOOL hostLocalCovers;
@property NSString *applicationID;
@property NSString *status;
@property NSString *activityName;
@property NSString *detailsTpl;
@property NSString *stateTpl;
@property NSString *largeTextTpl;
@property NSString *smallBadgeTextTpl;
@property NSString *pausedLabel;
@property NSString *idleText;
@property NSString *animatedArtworkURL;
@property NSString *motionAPIBase;
@property NSString *githubRepo;
@property NSString *githubBranch;
@property NSString *githubFolder;
@property double lyricsOffset;
+ (instancetype)shared;
- (NSDictionary *)toDict;
- (void)save;
@end

@implementation LRPCSettings
+ (instancetype)shared {
    static LRPCSettings *s; static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [LRPCSettings new];
        s.enabled = YES;
        s.showArtwork = YES;
        s.showTimestamps = YES;
        s.showSmallBadge = NO;
        s.animatedArtworkEnabled = NO;
        s.animatedArtworkFallbackToStatic = YES;
        s.motionAutoEnabled = NO;
        s.hostLocalCovers = YES;
        s.applicationID = @"";
        s.status = @"online";
        s.activityName = @"{artist}";
        s.detailsTpl = @"{title}";
        s.stateTpl = @"{artist}";
        s.largeTextTpl = @"{album}";
        s.smallBadgeTextTpl = @"{app}";
        s.pausedLabel = @"Paused";
        s.idleText = @"Nothing playing";
        s.animatedArtworkURL = @"";
        s.motionAPIBase = @"https://artwork.m8tec.top";
        s.githubRepo = @"VanillaShakeOwO/MusicRPC";
        s.githubBranch = @"main";
        s.githubFolder = @"artwork";
        s.lyricsOffset = 0;

        NSDictionary *d = [NSUserDefaults.standardUserDefaults dictionaryForKey:kLRPCConfigKey];
        if ([d isKindOfClass:NSDictionary.class]) {
            if (d[@"enabled"]) s.enabled = [d[@"enabled"] boolValue];
            if (d[@"showArtwork"]) s.showArtwork = [d[@"showArtwork"] boolValue];
            if (d[@"showTimestamps"]) s.showTimestamps = [d[@"showTimestamps"] boolValue];
            if (d[@"showSmallBadge"]) s.showSmallBadge = [d[@"showSmallBadge"] boolValue];
            if (d[@"animatedArtworkEnabled"]) s.animatedArtworkEnabled = [d[@"animatedArtworkEnabled"] boolValue];
            if (d[@"animatedArtworkFallbackToStatic"]) s.animatedArtworkFallbackToStatic = [d[@"animatedArtworkFallbackToStatic"] boolValue];
            if (d[@"motionAutoEnabled"]) s.motionAutoEnabled = [d[@"motionAutoEnabled"] boolValue];
            if (d[@"hostLocalCovers"]) s.hostLocalCovers = [d[@"hostLocalCovers"] boolValue];
            if ([d[@"applicationID"] isKindOfClass:NSString.class]) s.applicationID = d[@"applicationID"];
            if ([d[@"status"] isKindOfClass:NSString.class]) s.status = d[@"status"];
            if ([d[@"activityName"] isKindOfClass:NSString.class]) s.activityName = d[@"activityName"];
            if ([d[@"detailsTpl"] isKindOfClass:NSString.class]) s.detailsTpl = d[@"detailsTpl"];
            if ([d[@"stateTpl"] isKindOfClass:NSString.class]) s.stateTpl = d[@"stateTpl"];
            if ([d[@"largeTextTpl"] isKindOfClass:NSString.class]) s.largeTextTpl = d[@"largeTextTpl"];
            if ([d[@"smallBadgeTextTpl"] isKindOfClass:NSString.class]) s.smallBadgeTextTpl = d[@"smallBadgeTextTpl"];
            if ([d[@"pausedLabel"] isKindOfClass:NSString.class]) s.pausedLabel = d[@"pausedLabel"];
            if ([d[@"idleText"] isKindOfClass:NSString.class]) s.idleText = d[@"idleText"];
            if ([d[@"animatedArtworkURL"] isKindOfClass:NSString.class]) s.animatedArtworkURL = d[@"animatedArtworkURL"];
            if ([d[@"motionAPIBase"] isKindOfClass:NSString.class]) s.motionAPIBase = d[@"motionAPIBase"];
            if ([d[@"githubRepo"] isKindOfClass:NSString.class]) s.githubRepo = d[@"githubRepo"];
            if ([d[@"githubBranch"] isKindOfClass:NSString.class]) s.githubBranch = d[@"githubBranch"];
            if ([d[@"githubFolder"] isKindOfClass:NSString.class]) s.githubFolder = d[@"githubFolder"];
            if (d[@"lyricsOffset"]) s.lyricsOffset = [d[@"lyricsOffset"] doubleValue];
        }
    });
    return s;
}

- (NSDictionary *)toDict {
    return @{
        @"enabled": @(self.enabled),
        @"showArtwork": @(self.showArtwork),
        @"showTimestamps": @(self.showTimestamps),
        @"showSmallBadge": @(self.showSmallBadge),
        @"animatedArtworkEnabled": @(self.animatedArtworkEnabled),
        @"animatedArtworkFallbackToStatic": @(self.animatedArtworkFallbackToStatic),
        @"motionAutoEnabled": @(self.motionAutoEnabled),
        @"hostLocalCovers": @(self.hostLocalCovers),
        @"applicationID": self.applicationID ?: @"",
        @"status": self.status ?: @"online",
        @"activityName": self.activityName ?: @"{artist}",
        @"detailsTpl": self.detailsTpl ?: @"{title}",
        @"stateTpl": self.stateTpl ?: @"{artist}",
        @"largeTextTpl": self.largeTextTpl ?: @"{album}",
        @"smallBadgeTextTpl": self.smallBadgeTextTpl ?: @"{app}",
        @"pausedLabel": self.pausedLabel ?: @"Paused",
        @"idleText": self.idleText ?: @"Nothing playing",
        @"animatedArtworkURL": self.animatedArtworkURL ?: @"",
        @"motionAPIBase": self.motionAPIBase ?: @"https://artwork.m8tec.top",
        @"githubRepo": self.githubRepo ?: @"VanillaShakeOwO/MusicRPC",
        @"githubBranch": self.githubBranch ?: @"main",
        @"githubFolder": self.githubFolder ?: @"artwork",
        @"lyricsOffset": @(self.lyricsOffset)
    };
}

- (void)save {
    [NSUserDefaults.standardUserDefaults setObject:[self toDict] forKey:kLRPCConfigKey];
}
@end

@interface LRPC : NSObject
@property NSURLSession *session;
@property NSURLSessionWebSocketTask *socket;
@property NSTimer *heartbeat;
@property BOOL ready, acked, shouldRun;
@property NSInteger generation;
@property id seq;
@property NSDictionary *info;
@property NSString *signature, *artKey, *art;
@property double start;
@property NSMutableDictionary<NSString *, NSString *> *assetCache;
@property NSMutableDictionary<NSString *, NSString *> *hostedArtCache;
@property NSMutableSet<NSString *> *inflightArtKeys;
@end

@implementation LRPC
+ (instancetype)shared {
    static LRPC *s; static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [LRPC new];
        s.session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.defaultSessionConfiguration
                                                  delegate:nil delegateQueue:NSOperationQueue.mainQueue];
        s.assetCache = [NSMutableDictionary dictionary];
        NSDictionary *saved = [NSUserDefaults.standardUserDefaults dictionaryForKey:kLRPCArtCacheKey];
        s.hostedArtCache = [saved isKindOfClass:NSDictionary.class] ? [saved mutableCopy] : [NSMutableDictionary dictionary];
        s.inflightArtKeys = [NSMutableSet set];
    });
    return s;
}

- (NSString *)discordToken {
    return [[KCGet(@"discord.token") stringByReplacingOccurrencesOfString:@"\"" withString:@""]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

- (NSString *)githubToken {
    return [KCGet(@"github.token") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

- (void)connect {
    NSString *tok = [self discordToken];
    if (!tok.length || ![LRPCSettings shared].enabled) return;
    self.shouldRun = YES;
    if (self.socket) return;
    self.generation += 1;
    NSInteger gen = self.generation;
    self.ready = NO;
    self.seq = nil;
    self.socket = [self.session webSocketTaskWithURL:[NSURL URLWithString:@"wss://gateway.discord.gg/?v=10&encoding=json"]];
    self.socket.maximumMessageSize = 64 * 1024 * 1024;
    [self.socket resume];
    [self receive:self.socket gen:gen];
}

- (void)disconnect {
    self.shouldRun = NO;
    self.ready = NO;
    self.generation += 1;
    [self.heartbeat invalidate];
    self.heartbeat = nil;
    [self.socket cancelWithCloseCode:NSURLSessionWebSocketCloseCodeGoingAway reason:nil];
    self.socket = nil;
    self.seq = nil;
}

- (void)reconnect {
    NSURLSessionWebSocketTask *old = self.socket;
    self.ready = NO;
    self.generation += 1;
    NSInteger gen = self.generation;
    [self.heartbeat invalidate];
    self.heartbeat = nil;
    [old cancelWithCloseCode:NSURLSessionWebSocketCloseCodeGoingAway reason:nil];
    self.socket = nil;
    if (!self.shouldRun) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(connect) object:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.shouldRun && gen == self.generation) [self connect];
    });
}

- (void)send:(int)op data:(id)d {
    if (!self.socket || self.socket.state != NSURLSessionTaskStateRunning) return;
    NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"op": @(op), @"d": d ?: NSNull.null} options:0 error:nil];
    NSString *s = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    if (s) [self.socket sendMessage:[[NSURLSessionWebSocketMessage alloc] initWithString:s] completionHandler:^(NSError *e) {}];
}

- (void)sendPresenceWithActivities:(NSArray *)activities status:(NSString *)status {
    if (!self.ready) return;
    [self send:3 data:@{
        @"since": NSNull.null,
        @"activities": activities ?: @[],
        @"status": status.length ? status : @"online",
        @"afk": @NO
    }];
}

- (void)receive:(NSURLSessionWebSocketTask *)task gen:(NSInteger)gen {
    [task receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *m, NSError *e) {
        if (gen != self.generation || task != self.socket) return;
        if (e) {
            if (task.closeCode == 4004) { [self disconnect]; return; }
            [self reconnect];
            return;
        }
        NSString *raw = m.string ?: (m.data ? [[NSString alloc] initWithData:m.data encoding:NSUTF8StringEncoding] : nil);
        NSDictionary *p = raw ? [NSJSONSerialization JSONObjectWithData:[raw dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
        if (![p isKindOfClass:NSDictionary.class]) { [self receive:task gen:gen]; return; }
        int op = [p[@"op"] intValue];
        if (p[@"s"] && p[@"s"] != NSNull.null) self.seq = p[@"s"];
        if (op == 10) {
            self.acked = YES;
            double interval = ([p[@"d"][@"heartbeat_interval"] doubleValue] ?: 41250.0) / 1000.0;
            [self.heartbeat invalidate];
            self.heartbeat = [NSTimer scheduledTimerWithTimeInterval:interval repeats:YES block:^(NSTimer *t) {
                if (!self.acked) { [self reconnect]; return; }
                self.acked = NO;
                [self send:1 data:self.seq ?: NSNull.null];
            }];
            [self send:2 data:@{
                @"token": [self discordToken],
                @"properties": @{@"os": @"iOS", @"browser": @"Discord iOS", @"device": @"iPhone"}
            }];
        } else if (op == 11) {
            self.acked = YES;
        } else if (op == 1) {
            [self send:1 data:self.seq ?: NSNull.null];
        } else if (op == 7 || op == 9) {
            [self reconnect];
            return;
        } else if (op == 0 && [p[@"t"] isEqual:@"READY"]) {
            self.ready = YES;
            [self publish];
        }
        [self receive:task gen:gen];
    }];
}

- (void)update:(NSDictionary *)info {
    LRPCSettings *cfg = [LRPCSettings shared];
    if (!cfg.enabled) {
        [self sendPresenceWithActivities:@[] status:cfg.status];
        return;
    }
    self.info = info;
    BOOL playing = [info[MPNowPlayingInfoPropertyPlaybackRate] doubleValue] > 0;
    double start = NSDate.date.timeIntervalSince1970 - [info[MPNowPlayingInfoPropertyElapsedPlaybackTime] doubleValue];
    NSString *sig = [NSString stringWithFormat:@"%@|%@|%@|%d|%@|%@",
                     info[MPMediaItemPropertyTitle] ?: @"",
                     info[MPMediaItemPropertyArtist] ?: @"",
                     info[MPMediaItemPropertyAlbumTitle] ?: @"",
                     playing,
                     info[MPMediaItemPropertyPlaybackDuration] ?: @"",
                     [cfg toDict]];
    if ([sig isEqualToString:self.signature] && fabs(start - self.start) < 3) return;
    self.signature = sig;
    self.start = start;
    [self connect];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(publish) object:nil];
    [self performSelector:@selector(publish) withObject:nil afterDelay:1];
}

- (NSString *)fill:(NSString *)tpl {
    NSString *title = self.info[MPMediaItemPropertyTitle] ?: @"";
    NSString *artist = self.info[MPMediaItemPropertyArtist] ?: @"";
    NSString *album = self.info[MPMediaItemPropertyAlbumTitle] ?: @"";
    NSString *app = NSBundle.mainBundle.infoDictionary[@"CFBundleDisplayName"]
                 ?: NSBundle.mainBundle.infoDictionary[@"CFBundleName"] ?: @"Music";
    NSString *out = tpl ?: @"";
    out = [out stringByReplacingOccurrencesOfString:@"{title}" withString:title];
    out = [out stringByReplacingOccurrencesOfString:@"{artist}" withString:artist];
    out = [out stringByReplacingOccurrencesOfString:@"{album}" withString:album];
    out = [out stringByReplacingOccurrencesOfString:@"{app}" withString:app];
    if (out.length > 128) out = [out substringToIndex:128];
    return out;
}

- (void)publish {
    LRPCSettings *cfg = [LRPCSettings shared];
    if (!self.ready) return;
    if (!cfg.enabled) {
        [self sendPresenceWithActivities:@[] status:cfg.status];
        return;
    }

    NSMutableArray *activities = [NSMutableArray array];
    NSString *title = self.info[MPMediaItemPropertyTitle];
    BOOL playing = [self.info[MPNowPlayingInfoPropertyPlaybackRate] doubleValue] > 0;
    if (title.length > 0) {
        NSString *name = [self fill:cfg.activityName];
        if (name.length < 2) name = @"Music";
        NSString *details = [self fill:cfg.detailsTpl];
        NSString *state = [self fill:cfg.stateTpl];
        NSString *pausedLbl = [cfg.pausedLabel stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!playing && pausedLbl.length > 0) {
            state = state.length > 0 ? [NSString stringWithFormat:@"%@ · %@", state, pausedLbl] : pausedLbl;
        }

        NSMutableDictionary *a = [@{@"name": name, @"type": @2} mutableCopy];
        if (details.length > 0) a[@"details"] = details;
        if (state.length > 0) a[@"state"] = state;

        double dur = [self.info[MPMediaItemPropertyPlaybackDuration] doubleValue];
        if (cfg.showTimestamps && playing) {
            NSMutableDictionary *ts = [@{@"start": @((long long)(self.start * 1000))} mutableCopy];
            if (dur > 0) ts[@"end"] = @((long long)((self.start + dur) * 1000));
            a[@"timestamps"] = ts;
        }

        NSString *appID = [cfg.applicationID stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (cfg.showArtwork && appID.length > 0) {
            a[@"application_id"] = appID;
            NSString *key = [NSString stringWithFormat:@"%@|%@|%@",
                             self.info[MPMediaItemPropertyArtist] ?: @"",
                             title,
                             self.info[MPMediaItemPropertyAlbumTitle] ?: @""];
            if (![key isEqualToString:self.artKey]) {
                self.artKey = key;
                self.art = nil;
                [self resolveArtworkForKey:key appID:appID cfg:cfg];
            }
            if (self.art.length > 0) {
                NSMutableDictionary *assets = [@{@"large_image": self.art} mutableCopy];
                NSString *largeText = [self fill:cfg.largeTextTpl];
                if (largeText.length > 0) assets[@"large_text"] = largeText;
                if (cfg.showSmallBadge) {
                    NSString *badgeText = [self fill:cfg.smallBadgeTextTpl];
                    if (badgeText.length > 0) assets[@"small_text"] = badgeText;
                }
                a[@"assets"] = assets;
            }
        }
        [activities addObject:a];
    }
    [self sendPresenceWithActivities:activities status:cfg.status];
}

// MARK: - GIF & GitHub Hosting Helpers

- (NSData *)buildGIFDataFromImages:(NSArray<UIImage *> *)images frameDelay:(double)delay {
    if (!images.count) return nil;
    NSMutableData *outData = [NSMutableData data];
    CFStringRef gifType = (__bridge CFStringRef)UTTypeGIF.identifier;
    CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)outData, gifType, images.count, NULL);
    if (!dest) return nil;

    NSDictionary *fileProps = @{
        (__bridge id)kCGImagePropertyGIFDictionary: @{
            (__bridge id)kCGImagePropertyGIFLoopCount: @0
        }
    };
    CGImageDestinationSetProperties(dest, (__bridge CFDictionaryRef)fileProps);

    NSDictionary *frameProps = @{
        (__bridge id)kCGImagePropertyGIFDictionary: @{
            (__bridge id)kCGImagePropertyGIFDelayTime: @(MAX(0.04, delay))
        }
    };
    for (UIImage *img in images) {
        if (!img.CGImage) continue;
        CGImageDestinationAddImage(dest, img.CGImage, (__bridge CFDictionaryRef)frameProps);
    }
    BOOL ok = CGImageDestinationFinalize(dest);
    CFRelease(dest);
    return ok ? outData : nil;
}

- (NSString *)githubRawURLForPath:(NSString *)relPath cfg:(LRPCSettings *)cfg {
    NSString *repo = [cfg.githubRepo stringByReplacingOccurrencesOfString:@"https://github.com/" withString:@""];
    repo = [repo stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/"]];
    NSString *branch = cfg.githubBranch.length ? cfg.githubBranch : @"main";
    NSString *cleanPath = [relPath stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/"]];
    if (!repo.length || !cleanPath.length) return nil;
    return [NSString stringWithFormat:@"https://raw.githubusercontent.com/%@/%@/%@", repo, branch, cleanPath];
}

- (void)uploadData:(NSData *)data toGithubRelPath:(NSString *)relPath cfg:(LRPCSettings *)cfg completion:(void (^)(NSString *rawURL))done {
    NSString *ghToken = [self githubToken];
    NSString *repo = [cfg.githubRepo stringByReplacingOccurrencesOfString:@"https://github.com/" withString:@""];
    repo = [repo stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/"]];
    NSString *cleanPath = [relPath stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/"]];
    if (!ghToken.length || !repo.length || !cleanPath.length || !data.length) {
        done(nil);
        return;
    }

    NSString *api = [NSString stringWithFormat:@"https://api.github.com/repos/%@/contents/%@", repo, cleanPath];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:api]];
    req.HTTPMethod = @"PUT";
    [req setValue:[NSString stringWithFormat:@"Bearer %@", ghToken] forHTTPHeaderField:@"Authorization"];
    [req setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];

    NSDictionary *body = @{
        @"message": [NSString stringWithFormat:@"Upload %@", cleanPath.lastPathComponent],
        @"content": [data base64EncodedStringWithOptions:0],
        @"branch": cfg.githubBranch.length ? cfg.githubBranch : @"main"
    };
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];

    [[self.session dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        NSInteger code = [(NSHTTPURLResponse *)r statusCode];
        if (code == 200 || code == 201 || code == 422) {
            done([self githubRawURLForPath:cleanPath cfg:cfg]);
        } else {
            done(nil);
        }
    }] resume];
}

- (void)verifyAnimatedURL:(NSString *)urlStr completion:(void (^)(BOOL valid))done {
    NSURL *u = [NSURL URLWithString:urlStr];
    if (!u || ![u.scheme.lowercaseString isEqualToString:@"https"]) { done(NO); return; }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u];
    req.HTTPMethod = @"HEAD";
    req.timeoutInterval = 8;
    [[self.session dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)r;
        if (http.statusCode >= 200 && http.statusCode < 300) {
            done(YES);
        } else {
            done(NO);
        }
    }] resume];
}

- (void)lookupMotionArtworkForKey:(NSString *)key artist:(NSString *)artist album:(NSString *)album cfg:(LRPCSettings *)cfg completion:(void (^)(NSString *gifURL))done {
    NSString *slug = [[LRPCSha256Hex([NSString stringWithFormat:@"%@|%@", LRPCNorm(artist), LRPCNorm(album)])] substringToIndex:16];
    NSString *folder = cfg.githubFolder.length ? cfg.githubFolder : @"artwork";
    NSString *relPath = [NSString stringWithFormat:@"%@/motion/%@.gif", folder, slug];
    NSString *rawCandidate = [self githubRawURLForPath:relPath cfg:cfg];

    NSString *cached = self.hostedArtCache[slug];
    if (cached.length > 0) { done(cached); return; }

    if (rawCandidate.length > 0) {
        [self verifyAnimatedURL:rawCandidate completion:^(BOOL valid) {
            if (valid) {
                self.hostedArtCache[slug] = rawCandidate;
                [NSUserDefaults.standardUserDefaults setObject:self.hostedArtCache forKey:kLRPCArtCacheKey];
                done(rawCandidate);
                return;
            }
            [self queryMotionServiceForSlug:slug artist:artist album:album relPath:relPath cfg:cfg completion:done];
        }];
    } else {
        [self queryMotionServiceForSlug:slug artist:artist album:album relPath:relPath cfg:cfg completion:done];
    }
}

- (void)queryMotionServiceForSlug:(NSString *)slug artist:(NSString *)artist album:(NSString *)album relPath:(NSString *)relPath cfg:(LRPCSettings *)cfg completion:(void (^)(NSString *gifURL))done {
    NSString *base = [cfg.motionAPIBase stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/"]];
    if (!base.length) { done(nil); return; }

    NSURLComponents *c = [NSURLComponents componentsWithString:[NSString stringWithFormat:@"%@/motion", base]];
    c.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"artist" value:artist],
        [NSURLQueryItem queryItemWithName:@"album" value:album]
    ];
    [[self.session dataTaskWithURL:c.URL completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        NSDictionary *json = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        NSString *remoteArtURL = [json isKindOfClass:NSDictionary.class] ? json[@"url"] : nil;
        if (![remoteArtURL isKindOfClass:NSString.class] || !remoteArtURL.length) { done(nil); return; }

        [[self.session dataTaskWithURL:[NSURL URLWithString:remoteArtURL] completionHandler:^(NSData *mediaData, NSURLResponse *r2, NSError *e2) {
            if (!mediaData.length) { done(nil); return; }
            NSData *gifData = nil;
            if ([remoteArtURL.lowercaseString hasSuffix:@".gif"]) {
                gifData = mediaData;
            } else {
                UIImage *img = [UIImage imageWithData:mediaData];
                if (img) gifData = [self buildGIFDataFromImages:@[img] frameDelay:0.1];
            }
            if (!gifData.length) { done(remoteArtURL); return; }

            if ([self githubToken].length > 0) {
                [self uploadData:gifData toGithubRelPath:relPath cfg:cfg completion:^(NSString *hostedURL) {
                    NSString *finalURL = hostedURL.length ? hostedURL : remoteArtURL;
                    self.hostedArtCache[slug] = finalURL;
                    [NSUserDefaults.standardUserDefaults setObject:self.hostedArtCache forKey:kLRPCArtCacheKey];
                    done(finalURL);
                }];
            } else {
                done(remoteArtURL);
            }
        }] resume];
    }] resume];
}

- (void)registerExternalURL:(NSString *)urlStr appID:(NSString *)appID key:(NSString *)key completion:(void (^)(NSString *assetKey))done {
    if (!urlStr.length || !appID.length || ![self discordToken].length) { done(nil); return; }
    NSString *cached = self.assetCache[urlStr];
    if (cached.length > 0) { done(cached); return; }

    NSString *api = [NSString stringWithFormat:@"https://discord.com/api/v9/applications/%@/external-assets", appID];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:api]];
    req.HTTPMethod = @"POST";
    [req setValue:[self discordToken] forHTTPHeaderField:@"Authorization"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"urls": @[urlStr]} options:0 error:nil];

    [[self.session dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        id list = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        NSString *path = [list isKindOfClass:NSArray.class] ? [list firstObject][@"external_asset_path"] : nil;
        NSString *asset = path.length > 0 ? [@"mp:" stringByAppendingString:path] : nil;
        if (asset.length > 0) {
            if (self.assetCache.count > 500) [self.assetCache removeAllObjects];
            self.assetCache[urlStr] = asset;
        }
        if ([key isEqualToString:self.artKey]) done(asset);
        else done(nil);
    }] resume];
}

- (void)resolveArtworkForKey:(NSString *)key appID:(NSString *)appID cfg:(LRPCSettings *)cfg {
    NSString *title = self.info[MPMediaItemPropertyTitle] ?: @"";
    NSString *artist = self.info[MPMediaItemPropertyArtist] ?: @"";
    NSString *album = self.info[MPMediaItemPropertyAlbumTitle] ?: @"";

    if ([self.inflightArtKeys containsObject:key]) return;
    [self.inflightArtKeys addObject:key];

    void (^finish)(NSString *) = ^(NSString *assetKey) {
        [self.inflightArtKeys removeObject:key];
        if (assetKey.length > 0 && [key isEqualToString:self.artKey]) {
            self.art = assetKey;
            [self publish];
        }
    };

    if (cfg.animatedArtworkEnabled) {
        if (cfg.motionAutoEnabled && artist.length > 0 && album.length > 0) {
            [self lookupMotionArtworkForKey:key artist:artist album:album cfg:cfg completion:^(NSString *gifURL) {
                if (gifURL.length > 0) {
                    [self registerExternalURL:gifURL appID:appID key:key completion:finish];
                } else {
                    [self resolveManualOrStaticAnimatedForKey:key artist:artist title:title appID:appID cfg:cfg completion:finish];
                }
            }];
            return;
        }
        [self resolveManualOrStaticAnimatedForKey:key artist:artist title:title appID:appID cfg:cfg completion:finish];
        return;
    }

    [self lookupItunesStaticKey:key artist:artist title:title appID:appID completion:finish];
}

- (void)resolveManualOrStaticAnimatedForKey:(NSString *)key artist:(NSString *)artist title:(NSString *)title appID:(NSString *)appID cfg:(LRPCSettings *)cfg completion:(void (^)(NSString *assetKey))finish {
    NSString *animURL = cfg.animatedArtworkURL.length > 0 ? [self fill:cfg.animatedArtworkURL] : @"";
    if ([animURL hasPrefix:@"https://"]) {
        [self registerExternalURL:animURL appID:appID key:key completion:^(NSString *assetKey) {
            if (assetKey.length > 0) {
                finish(assetKey);
            } else if (cfg.animatedArtworkFallbackToStatic) {
                [self lookupItunesStaticKey:key artist:artist title:title appID:appID completion:finish];
            } else {
                finish(nil);
            }
        }];
        return;
    }
    if (cfg.animatedArtworkFallbackToStatic) {
        [self lookupItunesStaticKey:key artist:artist title:title appID:appID completion:finish];
    } else {
        finish(nil);
    }
}

- (void)lookupItunesStaticKey:(NSString *)key artist:(NSString *)artist title:(NSString *)title appID:(NSString *)appID completion:(void (^)(NSString *assetKey))finish {
    NSString *term = [NSString stringWithFormat:@"%@ %@", artist, title];
    NSURLComponents *c = [NSURLComponents componentsWithString:@"https://itunes.apple.com/search"];
    c.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"term" value:term],
        [NSURLQueryItem queryItemWithName:@"entity" value:@"song"],
        [NSURLQueryItem queryItemWithName:@"limit" value:@"1"]
    ];
    [[self.session dataTaskWithURL:c.URL completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        NSDictionary *j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        NSString *url = [[j[@"results"] firstObject][@"artworkUrl100"] stringByReplacingOccurrencesOfString:@"100x100" withString:@"600x600"];
        if (!url.length) { finish(nil); return; }
        [self registerExternalURL:url appID:appID key:key completion:finish];
    }] resume];
}

- (UIViewController *)topViewControllerForWindow:(UIWindow *)win {
    UIViewController *top = win.rootViewController;
    while (top.presentedViewController) top = top.presentedViewController;
    return top;
}

- (void)openSettings:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    if (![g.view isKindOfClass:UIWindow.class]) return;
    UIViewController *top = [self topViewControllerForWindow:(UIWindow *)g.view];
    if (!top) return;

    LRPCSettings *cfg = [LRPCSettings shared];
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"LayaRPC Settings"
        message:@"Leave token blank to keep saved value. Choose a section to configure."
        preferredStyle:UIAlertControllerStyleAlert];

    [al addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"Discord Token (saved in Keychain)";
        f.secureTextEntry = YES;
    }];
    [al addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"Application ID";
        f.keyboardType = UIKeyboardTypeNumberPad;
        f.text = cfg.applicationID;
    }];
    [al addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"Activity Name ({artist})";
        f.text = cfg.activityName;
    }];
    [al addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"Line 1 ({title}) / Line 2 ({artist})";
        f.text = [NSString stringWithFormat:@"%@ | %@", cfg.detailsTpl, cfg.stateTpl];
    }];

    [al addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        if (al.textFields[0].text.length > 0) KCSet(@"discord.token", al.textFields[0].text);
        cfg.applicationID = al.textFields[1].text ?: @"";
        cfg.activityName = al.textFields[2].text.length ? al.textFields[2].text : @"{artist}";
        NSArray<NSString *> *lines = [al.textFields[3].text componentsSeparatedByString:@"|"];
        cfg.detailsTpl = lines.count > 0 && lines[0].length ? lines[0] : @"{title}";
        cfg.stateTpl = lines.count > 1 && lines[1].length ? lines[1] : @"{artist}";
        [cfg save];
        self.artKey = nil;
        self.signature = nil;
        [self disconnect];
        [self connect];
    }]];

    [al addAction:[UIAlertAction actionWithTitle:@"More Options" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [self openMoreSettingsOn:top];
    }]];

    [al addAction:[UIAlertAction actionWithTitle:cfg.enabled ? @"Disable RPC" : @"Enable RPC" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        cfg.enabled = !cfg.enabled;
        [cfg save];
        if (!cfg.enabled) [self disconnect];
        else { self.signature = nil; [self connect]; }
    }]];

    [al addAction:[UIAlertAction actionWithTitle:@"Log out" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        KCSet(@"discord.token", @"");
        [self disconnect];
    }]];

    [al addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [top presentViewController:al animated:YES completion:nil];
}

- (void)openMoreSettingsOn:(UIViewController *)top {
    LRPCSettings *cfg = [LRPCSettings shared];
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"More LayaRPC Options"
        message:@"Status, paused label, animated art URL, and GitHub token."
        preferredStyle:UIAlertControllerStyleAlert];

    [al addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"Status (online/idle/dnd/invisible)";
        f.text = cfg.status;
    }];
    [al addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"Paused Label";
        f.text = cfg.pausedLabel;
    }];
    [al addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"Animated Artwork URL (https://...)";
        f.text = cfg.animatedArtworkURL;
    }];
    [al addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"GitHub Token (leave blank to keep)";
        f.secureTextEntry = YES;
    }];

    [al addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        cfg.status = al.textFields[0].text.length ? al.textFields[0].text : @"online";
        cfg.pausedLabel = al.textFields[1].text ?: @"";
        cfg.animatedArtworkURL = al.textFields[2].text ?: @"";
        cfg.animatedArtworkEnabled = cfg.animatedArtworkURL.length > 0;
        if (al.textFields[3].text.length > 0) KCSet(@"github.token", al.textFields[3].text);
        [cfg save];
        self.artKey = nil;
        self.signature = nil;
        if (self.ready) [self publish];
    }]];

    [al addAction:[UIAlertAction actionWithTitle:@"Toggle Auto Motion" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        cfg.motionAutoEnabled = !cfg.motionAutoEnabled;
        if (cfg.motionAutoEnabled) cfg.animatedArtworkEnabled = YES;
        [cfg save];
        self.artKey = nil;
        self.signature = nil;
        if (self.ready) [self publish];
    }]];

    [al addAction:[UIAlertAction actionWithTitle:@"Toggle Timestamps" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        cfg.showTimestamps = !cfg.showTimestamps;
        [cfg save];
        self.signature = nil;
        if (self.ready) [self publish];
    }]];

    [al addAction:[UIAlertAction actionWithTitle:@"Toggle Artwork" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        cfg.showArtwork = !cfg.showArtwork;
        [cfg save];
        self.signature = nil;
        if (self.ready) [self publish];
    }]];

    [al addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [top presentViewController:al animated:YES completion:nil];
}

- (void)attach:(NSNotification *)n {
    static NSHashTable *done; if (!done) done = [NSHashTable weakObjectsHashTable];
    if (![n.object isKindOfClass:UIWindow.class]) return;
    UIWindow *w = (UIWindow *)n.object;
    if ([done containsObject:w]) return;
    [done addObject:w];
    UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(openSettings:)];
    g.numberOfTouchesRequired = 3;
    g.cancelsTouchesInView = NO;
    [w addGestureRecognizer:g];
}
@end

%hook MPNowPlayingInfoCenter
- (void)setNowPlayingInfo:(NSDictionary *)info {
    %orig;
    NSDictionary *copy = [info copy];
    dispatch_async(dispatch_get_main_queue(), ^{ [[LRPC shared] update:copy]; });
}
%end

%ctor {
    %init;
    [NSNotificationCenter.defaultCenter addObserver:[LRPC shared] selector:@selector(attach:)
                                               name:UIWindowDidBecomeKeyNotification object:nil];
}
