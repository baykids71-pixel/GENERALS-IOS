// GeneralsX @feature OpenAI 15/12/2026 Add a native iOS folder-selection launcher.
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <CoreFoundation/CoreFoundation.h>

#include <SDL3/SDL.h>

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
@property(nonatomic, copy) NSString *language;
@property(nonatomic, strong) UIButton *languageControl;
@property(nonatomic, strong) UIView *languageMenu;
@property(nonatomic, strong) UILabel *mainTitle;
@property(nonatomic, strong) UILabel *mainSubtitle;
@property(nonatomic, strong) UILabel *platformLabel;
@property(nonatomic, strong) UILabel *playHint;
@property(nonatomic, strong) UILabel *baseHeading;
@property(nonatomic, strong) UILabel *zeroHourHeading;
@property(nonatomic, strong) UILabel *baseDetail;
@property(nonatomic, strong) UILabel *zeroHourDetail;
@property(nonatomic, strong) UIButton *basePickerButton;
@property(nonatomic, strong) UIButton *zeroHourPickerButton;
@end

@implementation GXLauncherViewController

- (NSString *)localized:(NSString *)key {
    NSDictionary *en = @{
        @"base":@"1. Base Generals", @"zero":@"2. Zero Hour",
        @"baseDetail":@"Select the Base Generals data folder", @"zeroDetail":@"Select the Zero Hour data folder",
        @"notSelected":@"Not selected", @"required":@"Required", @"selected":@"Selected",
        @"openBase":@"OPEN BASE GENERALS FOLDER", @"openZero":@"OPEN ZERO HOUR FOLDER",
        @"locked":@"PLAY is locked until both folders are selected.",
        @"play":@"PLAY", @"language":@"Language"
    };
    NSDictionary *idn = @{
        @"base":@"1. Base Generals", @"zero":@"2. Zero Hour",
        @"baseDetail":@"Pilih folder data Base Generals", @"zeroDetail":@"Pilih folder data Zero Hour",
        @"notSelected":@"Belum dipilih", @"required":@"Wajib", @"selected":@"Dipilih",
        @"openBase":@"BUKA FOLDER BASE GENERALS", @"openZero":@"BUKA FOLDER ZERO HOUR",
        @"locked":@"PLAY terkunci sampai kedua folder dipilih.",
        @"play":@"MAIN", @"language":@"Bahasa"
    };
    return ( [self.language isEqualToString:@"id"] ? idn : en )[key] ?: key;
}

- (void)applyLanguage:(NSString *)language {
    self.language = [language isEqualToString:@"id"] ? @"id" : @"en";
    [[NSUserDefaults standardUserDefaults] setObject:self.language forKey:@"GXLauncherLanguage"];
    [self.languageControl setTitle:( [self.language isEqualToString:@"id"] ? @"ID  ▾" : @"EN  ▾") forState:UIControlStateNormal];
    [self.languageControl setImage:[UIImage systemImageNamed:@"globe"] forState:UIControlStateNormal];
    self.languageControl.tintColor = UIColor.whiteColor;
    self.mainTitle.text = @"GENERALS";
    self.mainSubtitle.text = @"ZERO HOUR LAUNCHER";
    self.baseHeading.text = [self localized:@"base"];
    self.zeroHourHeading.text = [self localized:@"zero"];
    self.baseDetail.text = [self localized:@"baseDetail"];
    self.zeroHourDetail.text = [self localized:@"zeroDetail"];
    [self.basePickerButton setTitle:[@"  " stringByAppendingString:[self localized:@"openBase"]] forState:UIControlStateNormal];
    [self.zeroHourPickerButton setTitle:[@"  " stringByAppendingString:[self localized:@"openZero"]] forState:UIControlStateNormal];
    self.playHint.text = [self localized:@"locked"];
    [self refreshStatus];
}

- (void)toggleLanguageMenu {
    self.languageMenu.hidden = !self.languageMenu.hidden;
    [self.languageControl setTitle:(self.languageMenu.hidden
        ? ([self.language isEqualToString:@"id"] ? @"ID  ▾" : @"EN  ▾")
        : ([self.language isEqualToString:@"id"] ? @"ID  ▴" : @"EN  ▴")) forState:UIControlStateNormal];
}

- (UIButton *)languageOption:(NSString *)title language:(NSString *)language {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    button.contentEdgeInsets = UIEdgeInsetsMake(8, 12, 8, 12);
    [button addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
        [self applyLanguage:language];
        self.languageMenu.hidden = YES;
        [self toggleLanguageMenu];
    }] forControlEvents:UIControlEventTouchUpInside];
    return button;
}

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
    UILabel *folderTitle = [self makeLabel:@"Not selected" size:17 weight:UIFontWeightBold color:UIColor.whiteColor];
    UILabel *detail = [self makeLabel:subtitle size:13 weight:UIFontWeightRegular color:[UIColor colorWithWhite:0.72 alpha:1.0]];
    if (isBaseCard) { self.baseHeading = heading; self.baseDetail = detail; }
    else { self.zeroHourHeading = heading; self.zeroHourDetail = detail; }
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
    self.mainTitle = [self makeLabel:@"GENERALS" size:29 weight:UIFontWeightHeavy color:UIColor.whiteColor];
    self.mainTitle.textAlignment = NSTextAlignmentCenter;
    self.mainSubtitle = [self makeLabel:@"ZERO HOUR LAUNCHER" size:23 weight:UIFontWeightBold color:[UIColor colorWithWhite:0.88 alpha:1.0]];
    self.mainSubtitle.textAlignment = NSTextAlignmentCenter;
    self.platformLabel = [self makeLabel:@"iOS / iPadOS" size:15 weight:UIFontWeightMedium color:muted];
    self.platformLabel.textAlignment = NSTextAlignmentCenter;

    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[self.mainTitle, self.mainSubtitle, self.platformLabel]];
    header.axis = UILayoutConstraintAxisVertical;
    header.alignment = UIStackViewAlignmentCenter;
    header.spacing = 8;

    self.baseStatus = [self makeStatusDot];
    self.zeroHourStatus = [self makeStatusDot];

    self.basePickerButton = [self makeFolderButton:@"OPEN BASE GENERALS FOLDER" symbol:@"folder" accessibility:@"Choose Base Generals data folder"];
    [self.basePickerButton addTarget:self action:@selector(chooseBaseFolder) forControlEvents:UIControlEventTouchUpInside];
    self.zeroHourPickerButton = [self makeFolderButton:@"OPEN ZERO HOUR FOLDER" symbol:@"folder" accessibility:@"Choose Zero Hour data folder"];
    [self.zeroHourPickerButton addTarget:self action:@selector(chooseZeroHourFolder) forControlEvents:UIControlEventTouchUpInside];

    UIView *baseCard = [self makeFolderCardWithTitle:@"1. Base Generals" subtitle:@"Select the Base Generals data folder" button:self.basePickerButton status:self.baseStatus];
    UIView *zeroHourCard = [self makeFolderCardWithTitle:@"2. Zero Hour" subtitle:@"Select the Zero Hour data folder" button:self.zeroHourPickerButton status:self.zeroHourStatus];

    self.playButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.playButton setTitle:@"🔒  PLAY" forState:UIControlStateNormal];
    self.playButton.titleLabel.font = [UIFont systemFontOfSize:18 weight:UIFontWeightBold];
    [self.playButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.playButton.backgroundColor = [UIColor colorWithWhite:0.13 alpha:1.0];
    self.playButton.layer.cornerRadius = 28;
    self.playButton.accessibilityLabel = @"Play Generals Zero Hour";
    self.playButton.accessibilityHint = @"Enabled after both game folders pass validation.";
    [self.playButton addTarget:self action:@selector(playGame) forControlEvents:UIControlEventTouchUpInside];

    self.playHint = [self makeLabel:@"PLAY is locked until both folders are selected." size:13 weight:UIFontWeightMedium color:muted];
    self.playHint.textAlignment = NSTextAlignmentCenter;
    UILabel *watermark = [self makeLabel:@"Original repository owner: pinaypal" size:10 weight:UIFontWeightRegular color:[UIColor colorWithWhite:0.38 alpha:1.0]];
    watermark.textAlignment = NSTextAlignmentCenter;

    UIView *divider = [[UIView alloc] init];
    divider.backgroundColor = [UIColor colorWithWhite:0.12 alpha:1.0];
    [divider.heightAnchor constraintEqualToConstant:1].active = YES;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        header, divider, baseCard, zeroHourCard, self.playButton, self.playHint, watermark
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

    // Compact language capsule in the upper-left; its small triangle expands/collapses choices.
    self.languageControl = [UIButton buttonWithType:UIButtonTypeSystem];
    self.languageControl.layer.cornerRadius = 18;
    self.languageControl.layer.borderWidth = 1;
    self.languageControl.layer.borderColor = [UIColor colorWithWhite:0.28 alpha:1].CGColor;
    self.languageControl.backgroundColor = [UIColor colorWithWhite:0.08 alpha:1];
    [self.languageControl setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.languageControl.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    self.languageControl.contentEdgeInsets = UIEdgeInsetsMake(7, 10, 7, 10);
    [self.languageControl addTarget:self action:@selector(toggleLanguageMenu) forControlEvents:UIControlEventTouchUpInside];
    self.languageMenu = [[UIView alloc] init];
    self.languageMenu.backgroundColor = [UIColor colorWithWhite:0.09 alpha:1];
    self.languageMenu.layer.cornerRadius = 12;
    self.languageMenu.layer.borderWidth = 1;
    self.languageMenu.layer.borderColor = [UIColor colorWithWhite:0.25 alpha:1].CGColor;
    self.languageMenu.hidden = YES;
    UIStackView *languageOptions = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self languageOption:@"English" language:@"en"],
        [self languageOption:@"Bahasa Indonesia" language:@"id"]
    ]];
    languageOptions.axis = UILayoutConstraintAxisVertical;
    languageOptions.translatesAutoresizingMaskIntoConstraints = NO;
    [self.languageMenu addSubview:languageOptions];
    [NSLayoutConstraint activateConstraints:@[
        [languageOptions.leadingAnchor constraintEqualToAnchor:self.languageMenu.leadingAnchor],
        [languageOptions.trailingAnchor constraintEqualToAnchor:self.languageMenu.trailingAnchor],
        [languageOptions.topAnchor constraintEqualToAnchor:self.languageMenu.topAnchor constant:4],
        [languageOptions.bottomAnchor constraintEqualToAnchor:self.languageMenu.bottomAnchor constant:-4]
    ]];
    self.languageControl.translatesAutoresizingMaskIntoConstraints = NO;
    self.languageMenu.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.languageControl];
    [self.view addSubview:self.languageMenu];
    [NSLayoutConstraint activateConstraints:@[
        [self.languageControl.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:14],
        [self.languageControl.topAnchor constraintEqualToAnchor:safe.topAnchor constant:10],
        [self.languageMenu.leadingAnchor constraintEqualToAnchor:self.languageControl.leadingAnchor],
        [self.languageMenu.topAnchor constraintEqualToAnchor:self.languageControl.bottomAnchor constant:6],
        [self.languageMenu.widthAnchor constraintEqualToConstant:190]
    ]];
    [self applyLanguage:[[NSUserDefaults standardUserDefaults] stringForKey:@"GXLauncherLanguage"] ?: @"en"];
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

    titleLabel.text = valid ? (url.lastPathComponent ?: defaultTitle) : [self localized:@"notSelected"];
    titleLabel.textColor = valid ? UIColor.systemGreenColor : UIColor.whiteColor;
    badge.text = valid ? [self localized:@"selected"] : [self localized:@"required"];
    badge.textColor = valid ? [UIColor colorWithRed:0.40 green:0.95 blue:0.58 alpha:1.0] : [UIColor colorWithRed:1.0 green:0.43 blue:0.20 alpha:1.0];
    badge.backgroundColor = valid ? [UIColor colorWithRed:0.045 green:0.20 blue:0.10 alpha:1.0] : [UIColor colorWithRed:0.22 green:0.09 blue:0.045 alpha:1.0];
}

- (void)refreshStatus {
    // The user-selected folder is the game root. The engine discovers archives in its subfolders.
    BOOL baseOK = (self.baseURL != nil && self.baseURL.isFileURL);
    BOOL zhOK = (self.zeroHourURL != nil && self.zeroHourURL.isFileURL);

    [self updateFolderStatus:self.baseStatus valid:baseOK url:self.baseURL titleLabel:self.baseFolderTitle badge:self.baseRequiredBadge defaultTitle:[self localized:@"notSelected"]];
    [self updateFolderStatus:self.zeroHourStatus valid:zhOK url:self.zeroHourURL titleLabel:self.zeroHourFolderTitle badge:self.zeroHourRequiredBadge defaultTitle:@"Belum dipilih"];
    self.playButton.enabled = baseOK && zhOK;
    self.playButton.alpha = self.playButton.enabled ? 1.0 : 0.48;
    [self.playButton setTitle:(self.playButton.enabled ? [self localized:@"play"] : [@"🔒  " stringByAppendingString:[self localized:@"play"]]) forState:UIControlStateNormal];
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
    if (self.baseURL == nil || !self.baseURL.isFileURL ||
        self.zeroHourURL == nil || !self.zeroHourURL.isFileURL) return;

    setenv("CNC_GENERALS_PATH", self.baseURL.fileSystemRepresentation, 1);
    setenv("CNC_GENERALS_ZH_PATH", self.zeroHourURL.fileSystemRepresentation, 1);

    SDL_Log("[GXLauncher][diag] PLAY tapped; both folder URLs are present.");
    if (self.completion) self.completion(YES);
    [self dismissViewControllerAnimated:NO completion:^{
        SDL_Log("[GXLauncher][diag] launcher dismissed after PLAY.");
    }];
}

@end

// GeneralsX @feature OpenAI 15/12/2026 Present the native folder launcher on UIKit's main thread.
extern "C" bool GXRunLauncher(void) {
    __block BOOL finished = NO;
    __block BOOL accepted = NO;

    SDL_Log("[GXLauncher][diag] entry thread=%s appState=%ld",
             [NSThread isMainThread] ? "main" : "background",
             (long)UIApplication.sharedApplication.applicationState);

    void (^presentLauncher)(void) = ^{
        @autoreleasepool {
            UIApplication *app = UIApplication.sharedApplication;
            UIWindow *keyWindow = nil;
            NSUInteger sceneCount = 0;
            NSUInteger windowCount = 0;
            for (UIScene *scene in app.connectedScenes) {
                if (![scene isKindOfClass:[UIWindowScene class]]) continue;
                UIWindowScene *windowScene = (UIWindowScene *)scene;
                sceneCount++;
                SDL_Log("[GXLauncher][diag] scene=%p activationState=%ld windows=%lu",
                       (__bridge void *)windowScene, (long)windowScene.activationState,
                       (unsigned long)windowScene.windows.count);
                for (UIWindow *window in windowScene.windows) {
                    windowCount++;
                    SDL_Log("[GXLauncher][diag] sceneWindow=%p key=%d hidden=%d root=%p",
                           (__bridge void *)window, window.isKeyWindow, window.hidden,
                           (__bridge void *)window.rootViewController);
                    if (window.isKeyWindow) { keyWindow = window; break; }
                }
                if (keyWindow != nil) break;
            }

            // SDL's iOS bootstrap may use the legacy app-delegate lifecycle.
            if (keyWindow == nil) keyWindow = app.keyWindow;
            if (keyWindow == nil) {
                for (UIWindow *window in app.windows) {
                    windowCount++;
                    SDL_Log("[GXLauncher][diag] legacyWindow=%p key=%d hidden=%d root=%p",
                           (__bridge void *)window, window.isKeyWindow, window.hidden,
                           (__bridge void *)window.rootViewController);
                    if (!window.hidden && window.rootViewController != nil) {
                        keyWindow = window;
                        if (window.isKeyWindow) break;
                    }
                }
            }

            UIViewController *root = keyWindow.rootViewController;
            SDL_Log("[GXLauncher][diag] lookup result scenes=%lu windowsSeen=%lu keyWindow=%p root=%p",
                   (unsigned long)sceneCount, (unsigned long)windowCount,
                   (__bridge void *)keyWindow, (__bridge void *)root);
            if (root == nil) {
                SDL_Log("[GXLauncher][diag] FAIL reason=no_window_or_root appState=%ld",
                       (long)app.applicationState);
                finished = YES;
                return;
            }

            SDL_Log("[GXLauncher][diag] attempting presentation root=%p alreadyPresented=%p",
                   (__bridge void *)root, (__bridge void *)root.presentedViewController);
            GXLauncherViewController *launcher = [[GXLauncherViewController alloc] init];
            launcher.modalPresentationStyle = UIModalPresentationFullScreen;
            launcher.completion = ^(BOOL success) {
                accepted = success;
                finished = YES;
                SDL_Log("[GXLauncher][diag] completion invoked accepted=%d", success);
            };
            [root presentViewController:launcher animated:NO completion:^{
                SDL_Log("[GXLauncher][diag] PRESENTATION_COMPLETED presented=%d presenter=%p",
                       launcher.presentingViewController != nil,
                       (__bridge void *)launcher.presentingViewController);
            }];
        }
    };

    if ([NSThread isMainThread]) {
        // SDL_main can run on UIKit's main thread. Pump that run loop so the
        // queued UIKit presentation and button callbacks can execute.
        dispatch_async(dispatch_get_main_queue(), presentLauncher);
        while (!finished) {
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, true);
        }
    } else {
        // If SDL invokes its entry point off-main, never pump a background
        // thread's run loop while waiting for work queued to the main queue.
        // A semaphore safely bridges the UIKit callback back to SDL_main.
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        dispatch_async(dispatch_get_main_queue(), ^{
            presentLauncher();
            while (!finished) {
                CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, true);
            }
            dispatch_semaphore_signal(done);
        });
        dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    }

    SDL_Log("[GXLauncher][diag] exit accepted=%d finished=%d", accepted, finished);
    return accepted;
}
