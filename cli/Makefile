CC ?= cc
CFLAGS ?= -O2 -Wall -Wextra

UNAME_S := $(shell uname -s)
ifeq ($(UNAME_S),Darwin)
  LIBUSB_PREFIX := $(shell brew --prefix libusb 2>/dev/null || echo /opt/homebrew/opt/libusb)
  CPPFLAGS += -I$(LIBUSB_PREFIX)/include/libusb-1.0 -I$(LIBUSB_PREFIX)/include
  LDFLAGS  += -L$(LIBUSB_PREFIX)/lib -lusb-1.0
else
  CPPFLAGS += $(shell pkg-config --cflags libusb-1.0)
  LDFLAGS  += $(shell pkg-config --libs libusb-1.0)
endif

all: g9_ram_tool

g9_ram_tool: g9_ram_tool.c
	$(CC) $(CFLAGS) $(CPPFLAGS) -o $@ $< $(LDFLAGS)

clean:
	rm -f g9_ram_tool
