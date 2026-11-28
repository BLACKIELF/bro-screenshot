#import <Cocoa/Cocoa.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include "geometry.inc"

static NSUInteger checks;
static void Check(BOOL ok, const char *message) {
    checks++;
    if (!ok) { fprintf(stderr, "FAIL %s\n", message); exit(1); }
}

// Independent unit-grid oracle: does not use the production overlap function
// or candidate-edge enumeration.
static double Area(NSRect a, NSRect b) {
    return fmax(0, fmin(NSMaxX(a), NSMaxX(b)) - fmax(NSMinX(a), NSMinX(b))) *
           fmax(0, fmin(NSMaxY(a), NSMaxY(b)) - fmax(NSMinY(a), NSMinY(b)));
}

static NSRect CheckFrame(const char *name, NSRect selection, NSRect toolbar,
                         NSRect *screens, NSUInteger n) {
    NSRect result = TCPinToolbarFrame(NSMakeSize(284,30), toolbar, selection, screens, n);
    BOOL contained = NO;
    for (NSUInteger i = 0; i < n; i++) contained |= NSContainsRect(screens[i], result);
    Check(!NSIsEmptyRect(result), name);
    Check(contained, name);
    Check(result.size.width == 284 && result.size.height == 30, name);
    Check(Area(result, selection) == 0, name);
    Check(Area(result, toolbar) == 0, name);
    printf("PASS %s -> %s\n", name, NSStringFromRect(result).UTF8String);
    return result;
}

static uint32_t randomState = 1002;
static int Random(int limit) {
    randomState = randomState * 1664525u + 1013904223u;
    return (int)(randomState % (unsigned)limit);
}

int main(void) { @autoreleasepool {
    NSRect screen = NSMakeRect(0,0,1440,900);
    CheckFrame("bottom regression", NSMakeRect(300,0,1140,700),
               NSMakeRect(800,5,640,44), &screen,1);
    CheckFrame("only top strip", NSMakeRect(0,0,1440,840),
               NSMakeRect(800,0,640,44), &screen,1);
    CheckFrame("only bottom strip", NSMakeRect(0,60,1440,840),
               NSMakeRect(800,850,640,44), &screen,1);
    CheckFrame("only left strip", NSMakeRect(300,0,1140,900),
               NSMakeRect(800,850,640,44), &screen,1);
    CheckFrame("only right strip", NSMakeRect(0,0,1140,900),
               NSMakeRect(0,0,640,44), &screen,1);
    CheckFrame("exact 30pt strip", NSMakeRect(0,0,1440,870),
               NSMakeRect(800,0,640,44), &screen,1);
    CheckFrame("exact 284pt strip", NSMakeRect(284,0,1156,900),
               NSMakeRect(800,850,640,44), &screen,1);
    CheckFrame("native covers preferred strip", NSMakeRect(0,60,1440,840),
               NSMakeRect(500,0,640,44), &screen,1);
    NSRect visible = NSMakeRect(0,22,1440,848);
    NSRect edge = TCPinToolbarFrame(NSMakeSize(284,30), NSMakeRect(800,22,640,44),
                                    NSMakeRect(300,22,1140,600), &visible,1);
    Check(NSContainsRect(visible, edge), "visible-frame boundaries contain panel");
    NSRect negative = NSMakeRect(-1920,-1080,1920,1080);
    CheckFrame("negative display", NSMakeRect(-1620,-1080,1620,950),
               NSMakeRect(-640,-1080,640,44), &negative,1);
    NSRect displays[] = {screen, NSMakeRect(-1600,300,1600,900),
                         NSMakeRect(300,-1200,1440,900)};
    NSRect other = CheckFrame("fullscreen moves to another display", screen,
                              NSMakeRect(800,0,640,44), displays,3);
    Check(!NSContainsRect(screen,other), "uses a different display");
    NSRect full = TCPinToolbarFrame(NSMakeSize(284,30),
                                    NSMakeRect(1100,0,340,44), screen, &screen,1);
    printf("FULL -> %s\\n", NSStringFromRect(full).UTF8String);
    Check(NSContainsRect(screen,full), "fullscreen stays on screen");
    Check(Area(full,screen) == 284*30 &&
          Area(full,NSMakeRect(1100,0,340,44)) == 0,
          "fullscreen fallback keeps native controls free");
    Check(NSIsEmptyRect(TCPinToolbarFrame(NSMakeSize(284,30),full,screen,NULL,0)),
          "no displays");
    NSRect tiny = NSMakeRect(0,0,100,20);
    Check(NSIsEmptyRect(TCPinToolbarFrame(NSMakeSize(284,30),full,screen,&tiny,1)),
          "no display fits panel");

    for (int trial = 0; trial < 10000; trial++) {
        NSRect ss[] = {NSMakeRect(-24,3,20,16), NSMakeRect(3,-20,22,18)};
        NSUInteger n = 1 + Random(2);
        NSRect selection = NSMakeRect(-30+Random(60),-24+Random(44),
                                      1+Random(48),1+Random(40));
        NSRect toolbar = NSMakeRect(-28+Random(48),-20+Random(40),
                                    1+Random(15),1+Random(6));
        NSSize size = NSMakeSize(7,3);
        NSRect result = TCPinToolbarFrame(size,toolbar,selection,ss,n);
        double bestSelection = INFINITY, bestToolbar = INFINITY;
        for (NSUInteger i = 0; i < n; i++) {
            for (int x = NSMinX(ss[i]); x <= NSMaxX(ss[i])-size.width; x++)
                for (int y = NSMinY(ss[i]); y <= NSMaxY(ss[i])-size.height; y++) {
                    NSRect r = NSMakeRect(x,y,size.width,size.height);
                    double a = Area(r,selection), b = Area(r,toolbar);
                    if (a < bestSelection ||
                        (a == bestSelection && b < bestToolbar)) {
                        bestSelection = a; bestToolbar = b;
                    }
                }
        }
        Check(Area(result,selection) == bestSelection,
              "brute-force minimum selection overlap");
        Check(Area(result,toolbar) == bestToolbar,
              "brute-force minimum native overlap after content");
        BOOL contained = NO;
        for (NSUInteger i = 0; i < n; i++) contained |= NSContainsRect(ss[i],result);
        Check(contained, "random frame on one actual display (not display union)");
        NSRect movedScreens[] = {NSOffsetRect(ss[0], -2048.5, 900.5),
                                 NSOffsetRect(ss[1], -2048.5, 900.5)};
        NSRect moved = TCPinToolbarFrame(size,NSOffsetRect(toolbar,-2048.5,900.5),
                                         NSOffsetRect(selection,-2048.5,900.5),
                                         movedScreens,n);
        Check(NSEqualRects(NSOffsetRect(result,-2048.5,900.5),moved),
              "translation invariance, negative and half-point coordinates");
    }
    printf("PASS geometry: %lu assertions, edge/directional/fullscreen cases, "
           "10000 exhaustive-grid comparisons; no application/windows/capture\n",
           (unsigned long)checks);
    return 0;
} }
