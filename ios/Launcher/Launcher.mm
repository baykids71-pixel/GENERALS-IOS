// GeneralsX @feature OpenAI 15/12/2026 Add a native iOS folder-selection launcher.
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <CoreFoundation/CoreFoundation.h>

#include <cstdlib>

static NSString * const kBaseBookmarkKey = @"GXBaseGeneralsFolderBookmark";
static NSString * const kZHBookmarkKey = @"GXZeroHourFolderBookmark";

@interface GXLauncherViewController : UIViewController <UIDocumentPickerDelegate>
@property(nonatomic, copy) void (^completion)(BOOL);
@property(nonatomic, strong) NSURL *baseURL;
@property(nonatomic, strong) NSURL *zeroHourURL;
@property(nonatomic, strong) UIButton *playButton;
@property(nonatomic, strong) UILabel *baseStatus;
@property(nonatomic, strong) UILabel *zeroHourStatus;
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
        includingPropertiesForKeys:nil
        options:NSDirectoryEnumerationSkipsHiddenFiles
        error:&error];
    if (items == nil) return NO;

    for (NSURL *item in items) {
        if ([item.pathExtension caseInsensitiveCompare:@"big"] == NSOrderedSame) {
            return YES;
        }
    }
    return NO;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.035 green:0.055 blue:0.085 alpha:1.0];

    self.baseURL = [self restoreFolderForKey:kBaseBookmarkKey];
    self.zeroHourURL = [self restoreFolderForKey:kZHBookmarkKey];

    UILabel *title = [[UILabel alloc] init];
    title.text = @"COMMAND & CONQUER";
    title.textColor = [UIColor colorWithRed:0.95 green:0.72 blue:0.28 alpha:1.0];
    title.font = [UIFont systemFontOfSize:30 weight:UIFontWeightBlack];
    title.textAlignment = NSTextAlignmentCenter;

    UILabel *subtitle = [[UILabel alloc] init];
    subtitle.text = @"GENERALS  •  ZERO HOUR";
    subtitle.textColor = UIColor.whiteColor;
    subtitle.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    subtitle.textAlignment = NSTextAlignmentCenter;

    self.baseStatus = [[UILabel alloc] init];
    self.baseStatus.textColor = UIColor.lightGrayColor;
    self.baseStatus.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    self.baseStatus.textAlignment = NSTextAlignmentCenter;
    self.baseStatus.numberOfLines = 2;

    self.zeroHourStatus = [[UILabel alloc] init];
    self.zeroHourStatus.textColor = UIColor.lightGrayColor;
    self.zeroHourStatus.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    self.zeroHourStatus.textAlignment = NSTextAlignmentCenter;
    self.zeroHourStatus.numberOfLines = 2;

    UIButton *baseButton = [self makeButton:@"OPEN BASE GENERALS FOLDER"];
    [baseButton addTarget:self action:@selector(chooseBaseFolder) forControlEvents:UIControlEventTouchUpInside];

    UIButton *zeroHourButton = [self makeButton:@"OPEN ZERO HOUR FOLDER"];
    [zeroHourButton addTarget:self action:@selector(chooseZeroHourFolder) forControlEvents:UIControlEventTouchUpInside];

    self.playButton = [self makeButton:@"PLAY"];
    self.playButton.titleLabel.font = [UIFont systemFontOfSize:20 weight:UIFontWeightBlack];
    [self.playButton addTarget:self action:@selector(playGame) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        title, subtitle, baseButton, self.baseStatus, zeroHourButton, self.zeroHourStatus, self.playButton
    ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.distribution = UIStackViewDistributionEqualSpacing;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [stack.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:520],
        [stack.widthAnchor constraintEqualToAnchor:self.view.widthAnchor multiplier:0.72],
        [self.playButton.heightAnchor constraintEqualToConstant:54],
        [baseButton.heightAnchor constraintEqualToConstant:48],
        [zeroHourButton.heightAnchor constraintEqualToConstant:48]
    ]];

    [self refreshStatus];
}

- (UIButton *)makeButton:(NSString *)title {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.backgroundColor = [UIColor colorWithRed:0.12 green:0.19 blue:0.28 alpha:1.0];
    button.layer.cornerRadius = 10;
    button.layer.borderWidth = 1;
    button.layer.borderColor = [UIColor colorWithRed:0.72 green:0.55 blue:0.25 alpha:0.8].CGColor;
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    return button;
}

- (void)refreshStatus {
    BOOL baseOK = [self folderContainsBIGFiles:self.baseURL];
    BOOL zhOK = [self folderContainsBIGFiles:self.zeroHourURL];

    self.baseStatus.text = baseOK
        ? [NSString stringWithFormat:@"✓ %@", self.baseURL.lastPathComponent]
        : @"Not selected — choose the folder containing Generals .big files";
    self.zeroHourStatus.text = zhOK
        ? [NSString stringWithFormat:@"✓ %@", self.zeroHourURL.lastPathComponent]
        : @"Not selected — choose the folder containing Zero Hour .big files";

    self.baseStatus.textColor = baseOK ? UIColor.systemGreenColor : UIColor.lightGrayColor;
    self.zeroHourStatus.textColor = zhOK ? UIColor.systemGreenColor : UIColor.lightGrayColor;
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
