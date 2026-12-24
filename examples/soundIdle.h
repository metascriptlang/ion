int siWriteTone(const char *path, int ms);
int siOutputRunning(void);
int siHeardStart(void);
double siHeardMs(void);   // since the last siHeardStart
void siHeardStop(void);   // before another siHeardStart
