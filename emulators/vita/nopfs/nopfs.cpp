#include "PsvPfsParserConfig.h"
#include "rif2zrif.h"
#include "zRIF/keyflate.h"
#include "zrif2rif.h"

int execute(std::string &, std::string &, std::string &, F00DEncryptorTypes, std::string &, PfsProgressCallback) { return -1; }
std::string rif2zrif(std::ifstream &) { return {}; }
void zrif2rif(const std::string &, std::ofstream &) {}
int inflateKey(const uint8_t *, size_t, uint8_t *, size_t) { return -1; }
