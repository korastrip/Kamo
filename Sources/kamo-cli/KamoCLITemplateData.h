// Templates embedded at build time by cmake/EmbedTemplates.cmake.
#ifndef KAMO_CLI_TEMPLATE_DATA_H
#define KAMO_CLI_TEMPLATE_DATA_H

typedef struct {
    const char *name;
    const unsigned char *bytes;
    unsigned long length;
} KamoCLITemplateEntry;

extern const KamoCLITemplateEntry KamoCLITemplateEntries[];
extern const unsigned long KamoCLITemplateEntryCount;

#endif
