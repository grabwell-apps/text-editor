// our own lexer for user-defined languages (UDL). Our code, written from the behaviour described in the
// feature map; it shares no code with Notepad++.
#ifndef UDL_LEXER_H
#define UDL_LEXER_H

#ifdef __cplusplus
extern "C" {
#endif

/// A new lexer object (Scintilla ILexer5) for SCI_SETILEXER. Configure it with SCI_SETPROPERTY using the
/// `udl.*` keys documented in UDLLexer.cxx; the owning document releases it.
void *NWCreateUDLLexer(void);

#ifdef __cplusplus
}
#endif

#endif
