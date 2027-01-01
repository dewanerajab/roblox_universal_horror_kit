--!strict
--[[
	Area2: Permukiman Kosong
	Approved script text (Naskah Chapter 1) and the numbers of Area 2.
]]

local rows = { 22, 19, 24, 17, 21, 20 } -- 123: one fewer than the 124 on paper

local entries: { [string]: { Title: string, Text: string, Category: string? } } = {
	ResultPaper = {
		Title = "Kertas hasil di balai",
		Text = "Penghitungan penduduk, Hari 2. Tercatat: 124. Hadir: 124. Cocok. D. Aripin",
	},
	KnotRope = {
		Title = "Tali simpul di balai",
		Text = "Seratus dua puluh tiga. Kami menghitung dengan tangan, bukan dengan mulut.",
	},
	Plates = { Title = "Meja makan", Text = "Penghuni empat orang. Piring lima. Piring kelima bersih." },
	Peephole = {
		Title = "Pintu",
		Text = "Lubang intip setinggi mata. Di sisi dalam ada tulisan: “Lihat dulu wajahnya.”",
	},
	Bell = { Title = "Lonceng kayu", Text = "Ada di setiap rumah. Pemukulnya aus karena sering dipakai." },
	Wardrobe = {
		Title = "Lemari",
		Text = "Pakaian hangat dan alas kaki tidak ada. Barang berharga ditinggal.",
	},
	Stove = {
		Title = "Dapur deret 5",
		Text = "Nasi di rumah lain sudah berjamur. Tungku di sini masih hangat.",
	},
	YusranNote = {
		Title = "Kertas di dinding rumah Yusran",
		Text = "Aku sudah bilang ke Nek Imah, zaman sekarang mendata orang ya dibacakan namanya. "
			.. "Masa pakai tali terus. Pak Damar orangnya baik. Biar sekali ini selesai dan angkanya beres. Yusran",
	},
}
-- The notebook lists the six numbers and never adds them up.
for row, count in rows do
	entries["Row" .. row] = { Title = "Deret " .. row, Text = tostring(count), Category = "Chalk" }
end

return table.freeze({
	Rows = table.freeze(rows),
	Entries = entries,
	Hint = "Regu Riam, Damar biasa menandai tiang dengan kapur. Ada enam deret rumah.",
})
