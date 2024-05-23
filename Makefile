CC=clang
CFLAGS=-g
LDFLAGS=
OBJECT_FILES=obj/main.o
TARGET=x11-raw

$(TARGET): $(OBJECT_FILES)
	$(CC) -o $(TARGET) $(OBJECT_FILES) $(LDFLAGS)

obj/main.o: src/main.c
	gcc -c $(CFLAGS) src/main.c -o obj/main.o

.PHONY: clean
clean:
	rm -rf $(TARGET) $(OBJECT_FILES)
