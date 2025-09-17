CC=clang
CFLAGS=-g
LDFLAGS=-lXau
OBJECT_FILES_C=obj/main.o
OBJECT_FILES_ASM=obj/main2.o
TARGET=x11-raw-c
TARGET2=x11-raw-asm

all: $(TARGET) $(TARGET2)

$(TARGET2): $(OBJECT_FILES_ASM)
	ld -m elf_x86_64 -o $(TARGET2) $(OBJECT_FILES_ASM)

obj/main2.o: src/main.nasm
	nasm -f elf64 -F dwarf -g src/main.nasm -o obj/main2.o -w+orphan-labels

$(TARGET): $(OBJECT_FILES_C)
	$(CC) -o $(TARGET) $(OBJECT_FILES_C) $(LDFLAGS)

obj/main.o: src/main.c
	$(CC) -c $(CFLAGS) src/main.c -o obj/main.o

.PHONY: clean
clean:
	rm -rf $(TARGET) $(TARGET2) $(OBJECT_FILES_C) $(OBJECT_FILES_ASM)
