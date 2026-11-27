#import <UIKit/UIKit.h>

// UIKit can temporarily provide no document while the host changes focus.
static inline NSUUID * _Nullable EvenPhraseDocumentIdentifier(id<UITextDocumentProxy> _Nonnull proxy) {
    return proxy.documentIdentifier;
}
