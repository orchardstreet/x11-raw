CC=clang
CFLAGS=-g
LDFLAGS=-lXau
OBJECT_FILES_C=obj/main.o
OBJECT_FILES_ASM=obj/main2.o
OBJECT_FILES_ASM_PROD=obj/main3.o
INCLUDE_FILES_NASM=src/stdlib/syscalls-linux.mac src/stdlib/stdlib.inc
TARGET=x11-raw-c
TARGET2=x11-raw-nasm
TARGET3=x11-raw-nasm-prod
TARGET4=x11-raw-fasm

all: $(TARGET) $(TARGET2) $(TARGET3)

$(TARGET4): src/main.fasm
	fasm src/main.fasm $(TARGET4)
	chmod +x $(TARGET4)

$(TARGET3): $(OBJECT_FILES_ASM_PROD) $(INCLUDE_FILES_NASM)
	ld -m elf_x86_64 -s -o $(TARGET3) $(OBJECT_FILES_ASM_PROD)

obj/main3.o: src/main.nasm
	nasm -f elf64 src/main.nasm -o obj/main3.o -w+orphan-labels

$(TARGET2): $(OBJECT_FILES_ASM) $(INCLUDE_FILES_NASM)
	ld -m elf_x86_64 -o $(TARGET2) $(OBJECT_FILES_ASM)

obj/main2.o: src/main.nasm
	nasm -f elf64 -F dwarf -g src/main.nasm -o obj/main2.o -w+orphan-labels

$(TARGET): $(OBJECT_FILES_C)
	$(CC) -o $(TARGET) $(OBJECT_FILES_C) $(LDFLAGS)

obj/main.o: src/main.c
	$(CC) -c $(CFLAGS) src/main.c -o obj/main.o

.PHONY: clean
clean:
	rm -rf $(TARGET) $(TARGET2) $(TARGET3) $(TARGET4) $(OBJECT_FILES_C) $(OBJECT_FILES_ASM) $(OBJECT_FILES_ASM_PROD)
