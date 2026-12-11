// ============================================================================
// sine_rom.v - 4096 x 16 signed sine table, two independent read ports
//
//   q = round(32767 * sin(2*pi*(addr + 0.5) / 4096)), one clock of latency
//   Port A feeds the DAC, port B the DFT reference (sin, then cos at +1024).
//   Contents come from sim/gen_sine_rom.py -> rtl/sine_rom.hex.
//   Quartus infers a dual-port ROM in M9K blocks (64 kbit = 8 blocks).
//
//   ROM_FILE is relative to the tool's working directory: the default suits
//   Quartus (project root); the Questa testbenches pass "../rtl/sine_rom.hex".
// ============================================================================
module sine_rom #(
    parameter ROM_FILE = "rtl/sine_rom.hex"
)(
    input  wire               clk,
    input  wire [11:0]        addr_a,
    output reg  signed [15:0] q_a,
    input  wire [11:0]        addr_b,
    output reg  signed [15:0] q_b
);
    reg [15:0] rom [0:4095];
    initial $readmemh(ROM_FILE, rom);

    always @(posedge clk) begin
        q_a <= rom[addr_a];
        q_b <= rom[addr_b];
    end
endmodule
