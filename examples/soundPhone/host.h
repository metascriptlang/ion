void shRun(void (*tick)(void), void (*front)(int inFront));
void shLog(const char *line);
const char *shSession(void);
void shInterrupt(int began);
