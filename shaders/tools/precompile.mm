// The shader loader's side of compiling combinations ahead (precompile.py runs it):
//   precompile version
//       the Metal language version the game's run-time compiles use by default, as "4.0"
//   precompile flags <shader folder> <list> <text folder>
//       for each list line ("name static dynamic features"): writes <text folder>/<name>.metal once per
//       program, the text the game compiles (MetalModuleText), and prints the line with the macros the game
//       defines for it (MetalModuleDefines) as -D options. Combinations that don't decode go to stderr.
#include "mtlmodule.h"
#include <cstdio>
#include <cstring>
#include <fstream>
#include <map>
#include <string>

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "version")) {
            MTLCompileOptions *options = [[[MTLCompileOptions alloc] init] autorelease];
            const unsigned v = (unsigned)options.languageVersion;
            printf("%u.%u\n", v >> 16, v & 0xffff);
            return 0;
        }
        if (argc != 5 || strcmp(argv[1], "flags")) {
            fprintf(stderr, "usage: %s version | flags <shader folder> <list> <text folder>\n", argv[0]);
            return 2;
        }
        const std::string folder = argv[2], texts = argv[4];
        FILE *list = fopen(argv[3], "r");
        if (!list) {
            fprintf(stderr, "cannot read %s\n", argv[3]);
            return 1;
        }
        std::map<std::string, std::pair<bool, MetalModuleSource>> sources;
        char name[128];
        int staticIndex, dynamicIndex;
        unsigned features;
        int bad = 0;
        while (fscanf(list, "%127s %d %d %u", name, &staticIndex, &dynamicIndex, &features) == 4) {
            auto found = sources.find(name);
            if (found == sources.end()) {
                std::pair<bool, MetalModuleSource> loaded;
                std::string error;
                loaded.first = MetalModuleLoad(folder, name, loaded.second, error);
                if (!loaded.first)
                    fprintf(stderr, "%s: no shader file %s\n", name, error.c_str());
                else
                    std::ofstream(texts + "/" + name + ".metal") << MetalModuleText(loaded.second);
                found = sources.emplace(name, loaded).first;
            }
            if (!found->second.first) {
                ++bad;
                continue;
            }
            std::vector<std::pair<std::string, int>> defines;
            std::string error;
            if (!MetalModuleDefines(found->second.second, staticIndex, dynamicIndex, features, defines, error)) {
                fprintf(stderr, "%s %d %d %u: %s\n", name, staticIndex, dynamicIndex, features, error.c_str());
                ++bad;
                continue;
            }
            printf("%s %d %d %u", name, staticIndex, dynamicIndex, features);
            for (const auto &d : defines)
                printf(" -D%s=%d", d.first.c_str(), d.second);
            printf("\n");
        }
        fclose(list);
        return bad ? 1 : 0;
    }
}
