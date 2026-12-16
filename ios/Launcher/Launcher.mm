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
@property(nonatomic, strong) UILabel *baseFolderTitle;
@property(nonatomic, strong) UILabel *zeroHourFolderTitle;
@property(nonatomic, strong) UILabel *baseRequiredBadge;
@property(nonatomic, strong) UILabel *zeroHourRequiredBadge;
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

- (UILabel *)makeLabel:(NSString *)text size:(CGFloat)size weight:(UIFontWeight)weight color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = color;
    label.numberOfLines = 0;
    return label;
}

- (UIButton *)makeFolderButton:(NSString *)title symbol:(NSString *)symbol accessibility:(NSString *)accessibility {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightMedium];
    [button setImage:[UIImage systemImageNamed:symbol withConfiguration:config] forState:UIControlStateNormal];
    [button setTitle:[@"  " stringByAppendingString:title] forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    button.tintColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    [button setTitleColor:[UIColor colorWithWhite:0.78 alpha:1.0] forState:UIControlStateNormal];
    button.backgroundColor = UIColor.clearColor;
    button.layer.cornerRadius = 24;
    button.layer.borderWidth = 1.0;
    button.layer.borderColor = [UIColor colorWithWhite:0.18 alpha:1.0].CGColor;
    button.accessibilityLabel = accessibility;
    button.accessibilityTraits = UIAccessibilityTraitButton;
    button.contentEdgeInsets = UIEdgeInsetsMake(12, 12, 12, 12);
    return button;
}

- (UIView *)makeFolderCardWithTitle:(NSString *)title subtitle:(NSString *)subtitle button:(UIButton *)button status:(UIView *)status {
    UIView *card = [[UIView alloc] init];
    card.backgroundColor = UIColor.blackColor;
    card.layer.cornerRadius = 18;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = [UIColor colorWithWhite:0.19 alpha:1.0].CGColor;

    UILabel *heading = [self makeLabel:title size:19 weight:UIFontWeightBold color:UIColor.whiteColor];
    BOOL isBaseCard = [title hasPrefix:@"1."];
    UILabel *folderTitle = [self makeLabel:@"Belum dipilih" size:17 weight:UIFontWeightBold color:UIColor.whiteColor];
    UILabel *detail = [self makeLabel:subtitle size:13 weight:UIFontWeightRegular color:[UIColor colorWithWhite:0.72 alpha:1.0]];
    UILabel *required = [self makeLabel:@"Required" size:12 weight:UIFontWeightSemibold color:[UIColor colorWithRed:1.0 green:0.43 blue:0.20 alpha:1.0]];
    if (isBaseCard) self.baseFolderTitle = folderTitle; else self.zeroHourFolderTitle = folderTitle;
    if (isBaseCard) self.baseRequiredBadge = required; else self.zeroHourRequiredBadge = required;
    required.backgroundColor = [UIColor colorWithRed:0.22 green:0.09 blue:0.045 alpha:1.0];
    required.textAlignment = NSTextAlignmentCenter;
    required.layer.cornerRadius = 13;
    required.layer.masksToBounds = YES;

    UIStackView *statusText = [[UIStackView alloc] initWithArrangedSubviews:@[folderTitle, detail]];
    statusText.axis = UILayoutConstraintAxisVertical;
    statusText.spacing = 2;

    UIStackView *statusRow = [[UIStackView alloc] initWithArrangedSubviews:@[status, statusText, required]];
    statusRow.axis = UILayoutConstraintAxisHorizontal;
    statusRow.alignment = UIStackViewAlignmentCenter;
    statusRow.spacing = 12;

    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[heading, statusRow, button]];
    content.axis = UILayoutConstraintAxisVertical;
    content.spacing = 12;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [content.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        [content.topAnchor constraintEqualToAnchor:card.topAnchor constant:16],
        [content.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16],
        [required.widthAnchor constraintEqualToConstant:76],
        [required.heightAnchor constraintEqualToConstant:26],
        [status.widthAnchor constraintEqualToConstant:22],
        [status.heightAnchor constraintEqualToConstant:22],
        [button.heightAnchor constraintEqualToConstant:48]
    ]];
    return card;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.baseURL = [self restoreFolderForKey:kBaseBookmarkKey];
    self.zeroHourURL = [self restoreFolderForKey:kZHBookmarkKey];

    UIColor *muted = [UIColor colorWithWhite:0.76 alpha:1.0];
    UILabel *title = [self makeLabel:@"GENERALS" size:29 weight:UIFontWeightHeavy color:UIColor.whiteColor];
    title.textAlignment = NSTextAlignmentCenter;
    UILabel *subtitle = [self makeLabel:@"ZERO HOUR LAUNCHER" size:23 weight:UIFontWeightBold color:[UIColor colorWithWhite:0.88 alpha:1.0]];
    subtitle.textAlignment = NSTextAlignmentCenter;
    UILabel *platform = [self makeLabel:@"iOS / iPadOS" size:15 weight:UIFontWeightMedium color:muted];
    platform.textAlignment = NSTextAlignmentCenter;

    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[title, subtitle, platform]];
    header.axis = UILayoutConstraintAxisVertical;
    header.alignment = UIStackViewAlignmentCenter;
    header.spacing = 8;

    self.baseStatus = [self makeStatusDot];
    self.zeroHourStatus = [self makeStatusDot];

    UIButton *baseButton = [self makeFolderButton:@"OPEN BASE GENERALS FILE" symbol:@"folder" accessibility:@"Choose Base Generals data folder"];
    [baseButton addTarget:self action:@selector(chooseBaseFolder) forControlEvents:UIControlEventTouchUpInside];
    UIButton *zeroHourButton = [self makeFolderButton:@"OPEN ZERO HOUR FILE" symbol:@"folder" accessibility:@"Choose Zero Hour data folder"];
    [zeroHourButton addTarget:self action:@selector(chooseZeroHourFolder) forControlEvents:UIControlEventTouchUpInside];

    UIView *baseCard = [self makeFolderCardWithTitle:@"1. Base Generals" subtitle:@"Pilih folder data Base Generals" button:baseButton status:self.baseStatus];
    UIView *zeroHourCard = [self makeFolderCardWithTitle:@"2. Zero Hour" subtitle:@"Pilih folder data Zero Hour" button:zeroHourButton status:self.zeroHourStatus];

    self.playButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.playButton setTitle:@"🔒  PLAY" forState:UIControlStateNormal];
    self.playButton.titleLabel.font = [UIFont systemFontOfSize:18 weight:UIFontWeightBold];
    [self.playButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.playButton.backgroundColor = [UIColor colorWithWhite:0.13 alpha:1.0];
    self.playButton.layer.cornerRadius = 28;
    self.playButton.accessibilityLabel = @"Play Generals Zero Hour";
    self.playButton.accessibilityHint = @"Enabled after both game folders pass validation.";
    [self.playButton addTarget:self action:@selector(playGame) forControlEvents:UIControlEventTouchUpInside];

    UILabel *hint = [self makeLabel:@"PLAY terkunci sampai kedua folder dipilih dan valid." size:13 weight:UIFontWeightMedium color:muted];
    hint.textAlignment = NSTextAlignmentCenter;
    UILabel *watermark = [self makeLabel:@"Original repository owner: pinaypal" size:10 weight:UIFontWeightRegular color:[UIColor colorWithWhite:0.38 alpha:1.0]];
    watermark.textAlignment = NSTextAlignmentCenter;

    UIView *divider = [[UIView alloc] init];
    divider.backgroundColor = [UIColor colorWithWhite:0.12 alpha:1.0];
    [divider.heightAnchor constraintEqualToConstant:1].active = YES;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        header, divider, baseCard, zeroHourCard, self.playButton, hint, watermark
    ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.spacing = 14;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:560],
        [stack.widthAnchor constraintEqualToAnchor:safe.widthAnchor constant:-36],
        [stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:18],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-18],
        [header.heightAnchor constraintGreaterThanOrEqualToConstant:112],
        [baseCard.heightAnchor constraintGreaterThanOrEqualToConstant:190],
        [zeroHourCard.heightAnchor constraintGreaterThanOrEqualToConstant:190],
        [self.playButton.heightAnchor constraintEqualToConstant:56]
    ]];

    [self refreshStatus];
}

- (UIView *)makeStatusDot {
    UIView *dot = [[UIView alloc] init];
    dot.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1.0];
    dot.layer.cornerRadius = 11;
    dot.layer.borderWidth = 1.5;
    dot.layer.borderColor = [UIColor colorWithWhite:0.62 alpha:1.0].CGColor;
    dot.isAccessibilityElement = YES;
    dot.accessibilityLabel = @"Folder not validated";
    UIImageView *check = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark"]];
    check.tintColor = UIColor.whiteColor;
    check.contentMode = UIViewContentModeScaleAspectFit;
    check.tag = 7171;
    check.hidden = YES;
    check.translatesAutoresizingMaskIntoConstraints = NO;
    [dot addSubview:check];
    [NSLayoutConstraint activateConstraints:@[
        [check.centerXAnchor constraintEqualToAnchor:dot.centerXAnchor],
        [check.centerYAnchor constraintEqualToAnchor:dot.centerYAnchor],
        [check.widthAnchor constraintEqualToConstant:13],
        [check.heightAnchor constraintEqualToConstant:13]
    ]];
    return dot;
}

- (void)updateFolderStatus:(UIView *)status valid:(BOOL)valid url:(NSURL *)url titleLabel:(UILabel *)titleLabel badge:(UILabel *)badge defaultTitle:(NSString *)defaultTitle {
    status.backgroundColor = valid ? UIColor.systemGreenColor : [UIColor colorWithWhite:0.16 alpha:1.0];
    status.layer.borderColor = valid ? UIColor.systemGreenColor.CGColor : [UIColor colorWithWhite:0.62 alpha:1.0].CGColor;
    UIImageView *check = [status viewWithTag:7171];
    check.hidden = !valid;
    status.accessibilityLabel = valid ? @"Folder validated" : @"Folder not validated";

    titleLabel.text = valid ? (url.lastPathComponent ?: defaultTitle) : defaultTitle;
    titleLabel.textColor = valid ? UIColor.systemGreenColor : UIColor.whiteColor;
    badge.text = valid ? @"Selected" : @"Required";
    badge.textColor = valid ? [UIColor colorWithRed:0.40 green:0.95 blue:0.58 alpha:1.0] : [UIColor colorWithRed:1.0 green:0.43 blue:0.20 alpha:1.0];
    badge.backgroundColor = valid ? [UIColor colorWithRed:0.045 green:0.20 blue:0.10 alpha:1.0] : [UIColor colorWithRed:0.22 green:0.09 blue:0.045 alpha:1.0];
}

- (void)refreshStatus {
    BOOL baseOK = [self folderContainsBIGFiles:self.baseURL];
    BOOL zhOK = [self folderContainsBIGFiles:self.zeroHourURL];

    [self updateFolderStatus:self.baseStatus valid:baseOK url:self.baseURL titleLabel:self.baseFolderTitle badge:self.baseRequiredBadge defaultTitle:@"Belum dipilih"];
    [self updateFolderStatus:self.zeroHourStatus valid:zhOK url:self.zeroHourURL titleLabel:self.zeroHourFolderTitle badge:self.zeroHourRequiredBadge defaultTitle:@"Belum dipilih"];
    self.playButton.enabled = baseOK && zhOK;
    self.playButton.alpha = self.playButton.enabled ? 1.0 : 0.48;
    [self.playButton setTitle:(self.playButton.enabled ? @"PLAY" : @"🔒  PLAY") forState:UIControlStateNormal];
    self.playButton.backgroundColor = self.playButton.enabled
        ? [UIColor colorWithWhite:0.16 alpha:1.0]
        : [UIColor colorWithWhite:0.10 alpha:1.0];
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
