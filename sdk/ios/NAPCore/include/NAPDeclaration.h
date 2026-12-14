#pragma once

// Keep declaration metadata out of the shipped binary.
#ifdef NAP_EXTRACT
#define NAP_CAPABILITY(ID, TITLE, INPUTS, OUTPUTS, SOURCES) \
    __attribute__((annotate("nap|" ID "|" TITLE "|" INPUTS "|" OUTPUTS "|" SOURCES)))
#else
#define NAP_CAPABILITY(ID, TITLE, INPUTS, OUTPUTS, SOURCES)
#endif
