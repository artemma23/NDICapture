// Publishes captured frames to Syphon. The captured CVPixelBuffer is IOSurface-backed,
// so it is wrapped as a GL rectangle texture with no CPU copy and handed to SyphonOpenGLServer.
// Compiled with -fobjc-arc.
#import <Cocoa/Cocoa.h>
#import <IOSurface/IOSurface.h>
#import <OpenGL/OpenGL.h>
#import <OpenGL/CGLIOSurface.h>
#import <OpenGL/gl3.h>

#import "SyphonOpenGLServer.h"
#import "syphon_bridge.h"

@interface NCSyphonHolder : NSObject {
@public
    CGLContextObj ctx;
    GLuint tex;
}
@property (nonatomic, strong) SyphonOpenGLServer *server;
@end

@implementation NCSyphonHolder
@end

int syphon_available(void) { return 1; }

void *syphon_create(const char *name) {
    CGLPixelFormatAttribute attrs[] = {
        kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_3_2_Core,
        kCGLPFAAccelerated,
        kCGLPFAAllowOfflineRenderers,
        (CGLPixelFormatAttribute)0
    };
    CGLPixelFormatObj pf = NULL;
    GLint count = 0;
    if (CGLChoosePixelFormat(attrs, &pf, &count) != kCGLNoError || !pf) return NULL;
    CGLContextObj ctx = NULL;
    CGLCreateContext(pf, NULL, &ctx);
    CGLReleasePixelFormat(pf);
    if (!ctx) return NULL;

    NCSyphonHolder *h = [NCSyphonHolder new];
    h->ctx = ctx;
    CGLSetCurrentContext(ctx);
    glGenTextures(1, &h->tex);
    CGLSetCurrentContext(NULL);

    NSString *n = name ? [NSString stringWithUTF8String:name] : @"NDI Capture";
    h.server = [[SyphonOpenGLServer alloc] initWithName:n context:ctx options:nil];
    if (!h.server) {
        CGLSetCurrentContext(ctx);
        glDeleteTextures(1, &h->tex);
        CGLSetCurrentContext(NULL);
        CGLReleaseContext(ctx);
        return NULL;
    }
    return (__bridge_retained void *)h;
}

void syphon_publish(void *server, CVPixelBufferRef pb, int flipped) {
    if (!server || !pb) return;
    NCSyphonHolder *h = (__bridge NCSyphonHolder *)server;
    if (!h.server.hasClients) return;          // nobody watching → no GPU work
    IOSurfaceRef surf = CVPixelBufferGetIOSurface(pb);
    if (!surf) return;
    GLsizei w = (GLsizei)IOSurfaceGetWidth(surf);
    GLsizei ht = (GLsizei)IOSurfaceGetHeight(surf);

    CGLLockContext(h->ctx);
    CGLSetCurrentContext(h->ctx);
    glBindTexture(GL_TEXTURE_RECTANGLE, h->tex);
    CGLError err = CGLTexImageIOSurface2D(h->ctx, GL_TEXTURE_RECTANGLE, GL_RGBA, w, ht,
                                          GL_BGRA, GL_UNSIGNED_INT_8_8_8_8_REV, surf, 0);
    glBindTexture(GL_TEXTURE_RECTANGLE, 0);
    if (err == kCGLNoError) {
        [h.server publishFrameTexture:h->tex
                        textureTarget:GL_TEXTURE_RECTANGLE
                          imageRegion:NSMakeRect(0, 0, w, ht)
                    textureDimensions:NSMakeSize(w, ht)
                              flipped:(flipped != 0)];
    }
    glFlush();
    CGLSetCurrentContext(NULL);
    CGLUnlockContext(h->ctx);
}

int syphon_has_clients(void *server) {
    if (!server) return 0;
    NCSyphonHolder *h = (__bridge NCSyphonHolder *)server;
    return h.server.hasClients ? 1 : 0;
}

void syphon_destroy(void *server) {
    if (!server) return;
    NCSyphonHolder *h = (__bridge_transfer NCSyphonHolder *)server;
    [h.server stop];
    h.server = nil;
    CGLSetCurrentContext(h->ctx);
    glDeleteTextures(1, &h->tex);
    CGLSetCurrentContext(NULL);
    CGLReleaseContext(h->ctx);
}
