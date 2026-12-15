// GeneralsX @feature OpenAI 15/12/2026 Add a native iOS folder-selection launcher.
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <CoreFoundation/CoreFoundation.h>

#include <cstdlib>
#include <cstring>

static NSString * const kBaseBookmarkKey = @"GXBaseGeneralsFolderBookmark";
static NSString * const kZHBookmarkKey = @"GXZeroHourFolderBookmark";

@interface GXLauncherViewController : UIViewController <UIDocumentPickerDelegate>
@property(nonatomic, copy) void (^completion)(BOOL);
@property(nonatomic, strong) NSURL *baseURL;
@property(nonatomic, strong) NSURL *zeroHourURL;
@property(nonatomic, strong) UIButton *playButton;
@property(nonatomic, strong) UIView *baseStatus;
@property(nonatomic, strong) UIView *zeroHourStatus;
@property(nonatomic, assign) BOOL selectingBase;
@end

@implementation GXLauncherViewController

- (NSURL *)restoreFolderForKey:(NSString *)key {
    NSData *bookmark = [[NSUserDefaults standardUserDefaults] dataForKey:key];
    if (bookmark == nil) return nil;

    BOOL stale = NO;
    NSError *error = nil;
    NSURL *url = [NSURL URLByResolvingBookmarkData:bookmark
                                           options:0
                                     relativeToURL:nil
                               bookmarkDataIsStale:&stale
                                             error:&error];
    if (url == nil || stale) {
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:key];
        return nil;
    }
    [url startAccessingSecurityScopedResource];
    return url;
}

- (BOOL)folderContainsBIGFiles:(NSURL *)url {
    if (url == nil || !url.isFileURL) return NO;

    NSNumber *isDirectory = nil;
    NSError *error = nil;
    if (![url getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:&error] ||
        !isDirectory.boolValue) return NO;

    NSArray<NSURL *> *items = [[NSFileManager defaultManager]
        contentsOfDirectoryAtURL:url
        includingPropertiesForKeys:@[NSURLIsRegularFileKey, NSURLFileSizeKey]
        options:NSDirectoryEnumerationSkipsHiddenFiles
        error:&error];
    if (items == nil) return NO;

    // Match the engine's BIGF archive loader: require a readable, non-empty
    // top-level .big file with the BIGF magic, not just a filename extension.
    for (NSURL *item in items) {
        if ([item.pathExtension caseInsensitiveCompare:@"big"] != NSOrderedSame) continue;

        NSNumber *isRegular = nil;
        NSNumber *fileSize = nil;
        if (![item getResourceValue:&isRegular forKey:NSURLIsRegularFileKey error:nil] ||
            !isRegular.boolValue) continue;
        if (![item getResourceValue:&fileSize forKey:NSURLFileSizeKey error:nil] ||
            fileSize.unsignedLongLongValue < 12) continue;

        NSFileHandle *handle = [NSFileHandle fileHandleForReadingFromURL:item error:nil];
        if (handle == nil) continue;
        NSData *header = [handle readDataOfLength:4];
        [handle closeFile];
        if (header.length == 4 && memcmp(header.bytes, "BIGF", 4) == 0) {
            return YES;
        }
    }
    return NO;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.025 green:0.040 blue:0.065 alpha:1.0];

    self.baseURL = [self restoreFolderForKey:kBaseBookmarkKey];
    self.zeroHourURL = [self restoreFolderForKey:kZHBookmarkKey];

    // Screenshot-inspired layout: strong header, two separate folder cards,
    // and a prominent gold PLAY control. Keep visible UI glyph-only to avoid
    // reintroducing the CoreGraphics text-rasterization crash seen previously.
    UIImageView *crest = [[UIImageView alloc] initWithImage:
        [UIImage systemImageNamed:@"command"]];
    crest.tintColor = [UIColor colorWithRed:0.98 green:0.76 blue:0.30 alpha:1.0];
    crest.contentMode = UIViewContentModeScaleAspectFit;
    crest.translatesAutoresizingMaskIntoConstraints = NO;
    crest.accessibilityLabel = @"Generals Zero Hour launcher";

    UIButton *baseButton = [self makeIconButton:@"folder.badge.plus"
                                   accessibility:@"Choose base Generals folder"];
    [baseButton addTarget:self action:@selector(chooseBaseFolder) forControlEvents:UIControlEventTouchUpInside];

    UIButton *zeroHourButton = [self makeIconButton:@"folder.fill.badge.plus"
                                      accessibility:@"Choose Zero Hour folder"];
    [zeroHourButton addTarget:self action:@selector(chooseZeroHourFolder) forControlEvents:UIControlEventTouchUpInside];

    self.playButton = [self makeIconButton:@"play.fill" accessibility:@"Play Generals Zero Hour"];
    self.playButton.accessibilityHint = @"Enabled after both game folders pass validation.";
    [self.playButton addTarget:self action:@selector(playGame) forControlEvents:UIControlEventTouchUpInside];

    self.baseStatus = [self makeStatusDot];
    self.zeroHourStatus = [self makeStatusDot];

    UIView *baseCard = [self makeFolderCardWithButton:baseButton status:self.baseStatus];
    UIView *zeroHourCard = [self makeFolderCardWithButton:zeroHourButton status:self.zeroHourStatus];

    self.playButton.backgroundColor = [UIColor colorWithRed:0.82 green:0.59 blue:0.19 alpha:1.0];
    self.playButton.layer.borderColor = [UIColor colorWithRed:1.0 green:0.82 blue:0.43 alpha:1.0].CGColor;
    self.playButton.layer.borderWidth = 2.0;
    self.playButton.layer.cornerRadius = 18;
    self.playButton.tintColor = [UIColor colorWithRed:0.07 green:0.09 blue:0.12 alpha:1.0];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        crest, baseCard, zeroHourCard, self.playButton
    ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.distribution = UIStackViewDistributionEqualSpacing;
    stack.spacing = 18;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        [stack.widthAnchor constraintEqualToConstant:320],
        [stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:20],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-20],
        [crest.heightAnchor constraintEqualToConstant:72],
        [baseCard.heightAnchor constraintEqualToConstant:92],
        [zeroHourCard.heightAnchor constraintEqualToConstant:92],
        [self.playButton.heightAnchor constraintEqualToConstant:68],
        [self.baseStatus.widthAnchor constraintEqualToConstant:18],
        [self.baseStatus.heightAnchor constraintEqualToConstant:18],
        [self.zeroHourStatus.widthAnchor constraintEqualToConstant:18],
        [self.zeroHourStatus.heightAnchor constraintEqualToConstant:18]
    ]];

    [self refreshStatus];
}

- (UIView *)makeFolderCardWithButton:(UIButton *)button status:(UIView *)status {
    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [UIColor colorWithRed:0.075 green:0.105 blue:0.145 alpha:1.0];
    card.layer.cornerRadius = 16;
    card.layer.borderWidth = 1.5;
    card.layer.borderColor = [UIColor colorWithRed:0.55 green:0.43 blue:0.23 alpha:0.85].CGColor;
    card.layer.shadowColor = UIColor.blackColor.CGColor;
    card.layer.shadowOpacity = 0.28;
    card.layer.shadowRadius = 8;
    card.layer.shadowOffset = CGSizeMake(0, 4);

    button.translatesAutoresizingMaskIntoConstraints = NO;
    status.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:button];
    [card addSubview:status];

    [NSLayoutConstraint activateConstraints:@[
        [button.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [button.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
        [button.widthAnchor constraintEqualToConstant:66],
        [button.heightAnchor constraintEqualToConstant:58],
        [status.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-18],
        [status.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
        [status.leadingAnchor constraintGreaterThanOrEqualToAnchor:button.trailingAnchor constant:12]
    ]];
    return card;
}

- (UIButton *)makeIconButton:(NSString *)symbol accessibility:(NSString *)label {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.backgroundColor = [UIColor colorWithRed:0.12 green:0.19 blue:0.28 alpha:1.0];
    button.layer.cornerRadius = 14;
    button.layer.borderWidth = 1.5;
    button.layer.borderColor = [UIColor colorWithRed:0.72 green:0.55 blue:0.25 alpha:0.9].CGColor;
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:27 weight:UIImageSymbolWeightBold];
    [button setImage:[UIImage systemImageNamed:symbol withConfiguration:config] forState:UIControlStateNormal];
    button.tintColor = [UIColor colorWithRed:0.98 green:0.78 blue:0.36 alpha:1.0];
    button.accessibilityLabel = label;
    button.accessibilityTraits = UIAccessibilityTraitButton;
    return button;
}

- (UIView *)makeStatusDot {
    UIView *dot = [[UIView alloc] init];
    dot.backgroundColor = UIColor.darkGrayColor;
    dot.layer.cornerRadius = 9;
    dot.layer.borderWidth = 1;
    dot.layer.borderColor = UIColor.lightGrayColor.CGColor;
    dot.isAccessibilityElement = YES;
    dot.accessibilityLabel = @"Folder not validated";
    return dot;
}

- (void)refreshStatus {
    BOOL baseOK = [self folderContainsBIGFiles:self.baseURL];
    BOOL zhOK = [self folderContainsBIGFiles:self.zeroHourURL];

    self.baseStatus.backgroundColor = baseOK ? UIColor.systemGreenColor : UIColor.darkGrayColor;
    self.zeroHourStatus.backgroundColor = zhOK ? UIColor.systemGreenColor : UIColor.darkGrayColor;
    self.baseStatus.accessibilityLabel = baseOK ? @"Base Generals folder validated" : @"Base Generals folder missing or invalid";
    self.zeroHourStatus.accessibilityLabel = zhOK ? @"Zero Hour folder validated" : @"Zero Hour folder missing or invalid";
    self.playButton.enabled = baseOK && zhOK;
    self.playButton.alpha = self.playButton.enabled ? 1.0 : 0.35;
}

- (void)chooseBaseFolder {
    self.selectingBase = YES;
    [self presentFolderPicker];
}

- (void)chooseZeroHourFolder {
    self.selectingBase = NO;
    [self presentFolderPicker];
}

- (void)presentFolderPicker {
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeFolder] asCopy:NO];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
 didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (url == nil) return;

    BOOL accessStarted = [url startAccessingSecurityScopedResource];
    (void)accessStarted;

    if (![self folderContainsBIGFiles:url]) {
        [url stopAccessingSecurityScopedResource];
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:@"Invalid game folder"
            message:@"This folder must contain at least one .big game archive at its top level. Please select the actual game folder."
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }

    NSError *error = nil;
    NSData *bookmark = [url bookmarkDataWithOptions:0
                     includingResourceValuesForKeys:nil
                                      relativeToURL:nil
                                              error:&error];
    if (bookmark == nil) {
        [url stopAccessingSecurityScopedResource];
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:@"Could not save folder access"
            message:error.localizedDescription ?: @"iOS did not provide persistent access to this folder."
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }

    if (self.selectingBase) {
        if (self.baseURL != nil) [self.baseURL stopAccessingSecurityScopedResource];
        self.baseURL = url;
        [[NSUserDefaults standardUserDefaults] setObject:bookmark forKey:kBaseBookmarkKey];
    } else {
        if (self.zeroHourURL != nil) [self.zeroHourURL stopAccessingSecurityScopedResource];
        self.zeroHourURL = url;
        [[NSUserDefaults standardUserDefaults] setObject:bookmark forKey:kZHBookmarkKey];
    }
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self refreshStatus];
}

- (void)playGame {
    if (![self folderContainsBIGFiles:self.baseURL] ||
        ![self folderContainsBIGFiles:self.zeroHourURL]) return;

    setenv("CNC_GENERALS_PATH", self.baseURL.fileSystemRepresentation, 1);
    setenv("CNC_GENERALS_ZH_PATH", self.zeroHourURL.fileSystemRepresentation, 1);

    if (self.completion) self.completion(YES);
    [self dismissViewControllerAnimated:NO completion:nil];
}

@end

// GeneralsX @feature OpenAI 15/12/2026 Present the launcher before SDL initializes the game.
extern "C" bool GXRunLauncher(void) {
    __block BOOL finished = NO;
    __block BOOL accepted = NO;

    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *keyWindow = nil;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                if (window.isKeyWindow) { keyWindow = window; break; }
            }
            if (keyWindow != nil) break;
        }

        // The XcodeGen wrapper uses the legacy UIApplicationDelegate lifecycle
        // (no UIApplicationSceneManifest), so connectedScenes can be empty.
        // SDL owns the app window in that configuration; fall back to UIApplication
        // windows instead of silently leaving the user on a black launch screen.
        if (keyWindow == nil) {
            keyWindow = UIApplication.sharedApplication.keyWindow;
        }
        if (keyWindow == nil) {
            for (UIWindow *window in UIApplication.sharedApplication.windows) {
                if (!window.hidden && window.rootViewController != nil) {
                    keyWindow = window;
                    if (window.isKeyWindow) break;
                }
            }
        }

        UIViewController *root = keyWindow.rootViewController;
        if (root == nil) {
            NSLog(@"[GXLauncher] No host window/root view controller is ready.");
            finished = YES;
            accepted = NO;
            return;
        }

        NSLog(@"[GXLauncher] Presenting from host controller: %@", root);
        GXLauncherViewController *launcher = [[GXLauncherViewController alloc] init];
        launcher.modalPresentationStyle = UIModalPresentationFullScreen;
        launcher.completion = ^(BOOL success) {
            accepted = success;
            finished = YES;
        };
        [root presentViewController:launcher animated:NO completion:^{
            NSLog(@"[GXLauncher] Launcher presentation completed.");
        }];
    });

    while (!finished) {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, true);
    }
    return accepted;
}
