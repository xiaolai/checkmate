#ifndef PHONE_STOCKFISH_H
#define PHONE_STOCKFISH_H

#ifdef __cplusplus
extern "C" {
#endif

/* Starts Stockfish's UCI loop on a background thread. `network_file` is the NNUE file;
   its directory is where the engine looks up the default network. Returns 0, or -1 if it
   cannot start. Does not launch a process. */
int phone_stockfish_start(const char *network_file);

/* Writes one UCI command. The line is recorded exactly, without a trailing newline. */
void phone_stockfish_write(const char *line);

/* Blocks until the engine writes one line. Returns the length, or -1. */
int phone_stockfish_read_line(char *buffer, int capacity);

/* The pthread running the UCI loop, or 0 before it has entered that thread. */
unsigned long long phone_stockfish_engine_thread(void);

/* Child processes of this process. A search that stays in-process leaves the count unchanged. */
int phone_stockfish_child_count(void);

int phone_stockfish_command_count(void);
int phone_stockfish_command(int index, char *buffer, int capacity);

#ifdef __cplusplus
}
#endif

#endif
