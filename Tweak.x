#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>
#import <Security/Security.h>

static NSString *Pref(NSString *k, NSString *fallback) {
    NSString *v = [NSUserDefaults.standardUserDefaults stringForKey:k];
    return v.length ? v : fallback;
}

static NSDictionary *TokenQuery(void) {
    return @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
             (__bridge id)kSecAttrService: @"LayaRPC", (__bridge id)kSecAttrAccount: @"token"};
}
static NSString *LoadToken(void) {
    NSMutableDictionary *q = [TokenQuery() mutableCopy];
    q[(__bridge id)kSecReturnData] = @YES;
    CFTypeRef out = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)q, &out) != errSecSuccess) return nil;
    return [[NSString alloc] initWithData:CFBridgingRelease(out) encoding:NSUTF8StringEncoding];
}
static void SaveToken(NSString *t) {
    SecItemDelete((__bridge CFDictionaryRef)TokenQuery());
    if (!t.length) return;
    NSMutableDictionary *q = [TokenQuery() mutableCopy];
    q[(__bridge id)kSecValueData] = [t dataUsingEncoding:NSUTF8StringEncoding];
    q[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlock;
    SecItemAdd((__bridge CFDictionaryRef)q, NULL);
}

// Everything below runs on the main queue.
@interface LRPC : NSObject
@property NSURLSession *session;
@property NSURLSessionWebSocketTask *socket;
@property NSTimer *heartbeat;
@property BOOL ready, acked;
@property id seq;
@property NSDictionary *info;
@property NSString *signature, *artKey, *art;
@property double start;
@end

@implementation LRPC
+ (instancetype)shared {
    static LRPC *s; static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [LRPC new];
        s.session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.defaultSessionConfiguration
                                                  delegate:nil delegateQueue:NSOperationQueue.mainQueue];
    });
    return s;
}

- (void)connect {
    if (self.socket || !LoadToken()) return;
    self.socket = [self.session webSocketTaskWithURL:[NSURL URLWithString:@"wss://gateway.discord.gg/?v=10&encoding=json"]];
    self.socket.maximumMessageSize = 32 * 1024 * 1024; // READY is large
    [self.socket resume];
    [self receive:self.socket];
}

- (void)disconnect {
    [self.heartbeat invalidate];
    [self.socket cancelWithCloseCode:NSURLSessionWebSocketCloseCodeNormalClosure reason:nil];
    self.socket = nil; self.ready = NO; self.seq = nil;
}

- (void)reconnect {
    [self disconnect];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(connect) object:nil];
    [self performSelector:@selector(connect) withObject:nil afterDelay:5];
}

- (void)send:(int)op data:(id)d {
    NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"op": @(op), @"d": d ?: NSNull.null} options:0 error:nil];
    NSString *s = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    [self.socket sendMessage:[[NSURLSessionWebSocketMessage alloc] initWithString:s] completionHandler:^(NSError *e) {}];
}

- (void)receive:(NSURLSessionWebSocketTask *)task {
    [task receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *m, NSError *e) {
        if (task != self.socket) return;
        if (e) {
            NSLog(@"[LayaRPC] socket closed %ld %@", (long)task.closeCode, e.localizedDescription);
            if (task.closeCode == 4004) [self disconnect]; // bad token: do not retry
            else [self reconnect];
            return;
        }
        NSDictionary *p = m.string ? [NSJSONSerialization JSONObjectWithData:[m.string dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
        int op = [p[@"op"] intValue];
        if (p[@"s"] && p[@"s"] != NSNull.null) self.seq = p[@"s"];
        if (op == 10) {
            self.acked = YES;
            [self.heartbeat invalidate];
            self.heartbeat = [NSTimer scheduledTimerWithTimeInterval:[p[@"d"][@"heartbeat_interval"] doubleValue] / 1000.0 repeats:YES block:^(NSTimer *t) {
                if (!self.acked) { [self reconnect]; return; }
                self.acked = NO;
                [self send:1 data:self.seq];
            }];
            [self send:2 data:@{@"token": LoadToken() ?: @"",
                                @"properties": @{@"os": @"iOS", @"browser": @"Discord iOS", @"device": @"iPhone"}}];
        } else if (op == 11) self.acked = YES;
        else if (op == 1) [self send:1 data:self.seq];
        else if (op == 7 || op == 9) { [self reconnect]; return; }
        else if (op == 0 && [p[@"t"] isEqual:@"READY"]) { self.ready = YES; [self publish]; }
        [self receive:task];
    }];
}

- (void)update:(NSDictionary *)info {
    self.info = info;
    BOOL playing = [info[MPNowPlayingInfoPropertyPlaybackRate] doubleValue] > 0;
    double start = NSDate.date.timeIntervalSince1970 - [info[MPNowPlayingInfoPropertyElapsedPlaybackTime] doubleValue];
    NSString *sig = [NSString stringWithFormat:@"%@|%@|%d|%@", info[MPMediaItemPropertyTitle], info[MPMediaItemPropertyArtist], playing, info[MPMediaItemPropertyPlaybackDuration]];
    if ([sig isEqualToString:self.signature] && fabs(start - self.start) < 3) return; // nothing changed
    self.signature = sig; self.start = start;
    [self connect];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(publish) object:nil];
    [self performSelector:@selector(publish) withObject:nil afterDelay:1];
}

- (NSString *)fill:(NSString *)tpl {
    NSDictionary *map = @{@"{title}": self.info[MPMediaItemPropertyTitle] ?: @"",
                          @"{artist}": self.info[MPMediaItemPropertyArtist] ?: @"",
                          @"{album}": self.info[MPMediaItemPropertyAlbumTitle] ?: @""};
    for (NSString *k in map) tpl = [tpl stringByReplacingOccurrencesOfString:k withString:map[k]];
    if (tpl.length > 128) tpl = [tpl substringToIndex:128];
    return tpl.length >= 2 ? tpl : @"Music";
}

- (void)publish {
    if (!self.ready) return;
    NSMutableArray *activities = [NSMutableArray array];
    NSString *title = self.info[MPMediaItemPropertyTitle];
    if (title && [self.info[MPNowPlayingInfoPropertyPlaybackRate] doubleValue] > 0) {
        NSMutableDictionary *a = [@{@"name": @"YouTube Music", @"type": @2,
                                    @"details": [self fill:Pref(@"lrpc_line1", @"{title}")],
                                    @"state": [self fill:Pref(@"lrpc_line2", @"{artist}")]} mutableCopy];
        double dur = [self.info[MPMediaItemPropertyPlaybackDuration] doubleValue];
        NSMutableDictionary *ts = [@{@"start": @((long long)(self.start * 1000))} mutableCopy];
        if (dur > 0) ts[@"end"] = @((long long)((self.start + dur) * 1000));
        a[@"timestamps"] = ts;
        NSString *appID = Pref(@"lrpc_app", nil);
        if (appID) {
            a[@"application_id"] = appID;
            NSString *key = [NSString stringWithFormat:@"%@ %@", self.info[MPMediaItemPropertyArtist] ?: @"", title];
            if (![key isEqualToString:self.artKey]) { self.artKey = key; self.art = nil; [self findArt:key app:appID]; }
            if (self.art) a[@"assets"] = @{@"large_image": self.art};
        }
        [activities addObject:a];
    }
    [self send:3 data:@{@"since": @0, @"activities": activities, @"status": @"online", @"afk": @NO}];
}

// Static cover from the iTunes Search API, registered as a Discord external asset.
- (void)findArt:(NSString *)key app:(NSString *)appID {
    NSURLComponents *c = [NSURLComponents componentsWithString:@"https://itunes.apple.com/search"];
    c.queryItems = @[[NSURLQueryItem queryItemWithName:@"term" value:key],
                     [NSURLQueryItem queryItemWithName:@"entity" value:@"song"],
                     [NSURLQueryItem queryItemWithName:@"limit" value:@"1"]];
    [[self.session dataTaskWithURL:c.URL completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        NSDictionary *j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        NSString *url = [[j[@"results"] firstObject][@"artworkUrl100"] stringByReplacingOccurrencesOfString:@"100x100" withString:@"600x600"];
        if (!url || !LoadToken()) return;
        NSString *api = [NSString stringWithFormat:@"https://discord.com/api/v9/applications/%@/external-assets", appID];
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:api]];
        req.HTTPMethod = @"POST";
        [req setValue:LoadToken() forHTTPHeaderField:@"Authorization"];
        [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        req.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"urls": @[url]} options:0 error:nil];
        [[self.session dataTaskWithRequest:req completionHandler:^(NSData *d2, NSURLResponse *r2, NSError *e2) {
            id list = d2 ? [NSJSONSerialization JSONObjectWithData:d2 options:0 error:nil] : nil;
            if (![list isKindOfClass:NSArray.class] || ![key isEqualToString:self.artKey]) return;
            NSString *path = [list firstObject][@"external_asset_path"];
            if (path) { self.art = [@"mp:" stringByAppendingString:path]; [self publish]; }
        }] resume];
    }] resume];
}

// Three-finger long press opens settings.
- (void)openSettings:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    UIViewController *top = ((UIWindow *)g.view).rootViewController;
    while (top.presentedViewController) top = top.presentedViewController;
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"LayaRPC"
        message:@"Token, application ID, line 1, line 2. Leave token empty to keep the saved one." preferredStyle:UIAlertControllerStyleAlert];
    [al addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Token"; f.secureTextEntry = YES; }];
    [al addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Application ID"; f.text = Pref(@"lrpc_app", nil); }];
    [al addTextFieldWithConfigurationHandler:^(UITextField *f) { f.text = Pref(@"lrpc_line1", @"{title}"); }];
    [al addTextFieldWithConfigurationHandler:^(UITextField *f) { f.text = Pref(@"lrpc_line2", @"{artist}"); }];
    [al addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        if (al.textFields[0].text.length) SaveToken(al.textFields[0].text);
        NSUserDefaults *u = NSUserDefaults.standardUserDefaults;
        [u setObject:al.textFields[1].text forKey:@"lrpc_app"];
        [u setObject:al.textFields[2].text forKey:@"lrpc_line1"];
        [u setObject:al.textFields[3].text forKey:@"lrpc_line2"];
        self.artKey = nil;
        [self disconnect]; [self connect];
    }]];
    [al addAction:[UIAlertAction actionWithTitle:@"Log out" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        SaveToken(nil); [self disconnect];
    }]];
    [al addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [top presentViewController:al animated:YES completion:nil];
}

- (void)attach:(NSNotification *)n {
    static NSHashTable *done; if (!done) done = [NSHashTable weakObjectsHashTable];
    UIWindow *w = n.object;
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
