// Reflected Ethernet CRC-32, one on-wire bit at a time.
function [31:0] crc32_bit;
    input [31:0] crc;
    input data_bit;
    begin
        crc32_bit = (crc >> 1) ^ ((crc[0] ^ data_bit) ? 32'hedb88320 : 32'd0);
    end
endfunction
