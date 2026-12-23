uint32_t Board::read_register(uint8_t address) {
    return read_raw_register(address);
}

void Board::program(const char* image_path) {
    write_register(0x02, 0);
    std::ifstream image(image_path);
    unsigned int word;
    unsigned int words = 0;
    while (image >> std::hex >> word) {
        if (words >= 96 || word > 0xffff) throw std::runtime_error("PRU program out of range");
        write_register(0x03, word);
        ++words;
    }
    if (!words || !image.eof()) throw std::runtime_error("Invalid PRU firmware image");
    write_register(0x00, 1);
}
