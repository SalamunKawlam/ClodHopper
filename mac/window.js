// The app's window on macOS: a native window holding a web view. Run by
// osascript with the page's address and the icon's path.
ObjC.import('Cocoa');
ObjC.import('WebKit');

function run(argv) {
  const url = argv[0], icon = argv[1];
  const app = $.NSApplication.sharedApplication;
  app.setActivationPolicy($.NSApplicationActivationPolicyRegular);

  ObjC.registerSubclass({
    name: 'CAWindowDelegate',
    methods: {
      'applicationShouldTerminateAfterLastWindowClosed:': { types: ['bool', ['id']], implementation: function (a) { return true; } },
    },
  });
  const delegate = $.CAWindowDelegate.alloc.init;
  app.delegate = delegate;

  if (icon) {
    const img = $.NSImage.alloc.initWithContentsOfFile(icon);
    if (img && !img.isNil()) app.applicationIconImage = img;
  }

  // Menus: the web view needs an Edit menu for Cmd+C / Cmd+V to work.
  const bar = $.NSMenu.alloc.init;
  const add = (title, items) => {
    const top = $.NSMenuItem.alloc.init;
    const menu = $.NSMenu.alloc.initWithTitle(title);
    items.forEach((i) => menu.addItemWithTitleActionKeyEquivalent(i[0], i[1], i[2]));
    top.submenu = menu;
    bar.addItem(top);
  };
  add('ClodHopper', [['Hide ClodHopper', 'hide:', 'h'], ['Quit ClodHopper', 'terminate:', 'q']]);
  add('Edit', [['Undo', 'undo:', 'z'], ['Cut', 'cut:', 'x'], ['Copy', 'copy:', 'c'], ['Paste', 'paste:', 'v'], ['Select All', 'selectAll:', 'a']]);
  add('Window', [['Close', 'performClose:', 'w'], ['Minimize', 'performMiniaturize:', 'm']]);
  app.mainMenu = bar;

  const frame = $.NSMakeRect(0, 0, 700, 800);
  const style = $.NSWindowStyleMaskTitled | $.NSWindowStyleMaskClosable | $.NSWindowStyleMaskMiniaturizable | $.NSWindowStyleMaskResizable;
  const win = $.NSWindow.alloc.initWithContentRectStyleMaskBackingDefer(frame, style, $.NSBackingStoreBuffered, false);
  win.title = 'ClodHopper';
  win.releasedWhenClosed = false;
  win.minSize = $.NSMakeSize(560, 520);
  // See-through title bar: the page reaches the top edge and leaves room for the
  // window's buttons (#window tells it to). Without this the bar is just grey.
  let page = url;
  try {
    win.titlebarAppearsTransparent = true;
    win.titleVisibility = 1;           // hidden: the page shows the logo and name there
    win.styleMask = style | (1 << 15); // the page goes under the title bar
    page = url + '#window';
  } catch (e) { }
  const view = $.WKWebView.alloc.initWithFrameConfiguration(frame, $.WKWebViewConfiguration.alloc.init);
  win.contentView = view;
  view.loadRequest($.NSURLRequest.requestWithURL($.NSURL.URLWithString(page)));
  win.center;
  win.makeKeyAndOrderFront(null);
  app.activateIgnoringOtherApps(true);
  app.run;
}
