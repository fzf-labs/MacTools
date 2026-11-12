# Invoice Assistant

Open Invoice Assistant from the menu bar or Launcher. Parsing, layout, renaming, and filing all happen on this Mac. The plugin does not send invoice files or extracted fields over the network. Closing the window clears the queue. Files you already exported, copied, or renamed stay where you put them.

The window has four tools:

1. **Merge and print.** Add PDF invoices or images of invoices. Automatic layout puts a full-page invoice two-up on A4, and packs smaller pages four-up when they stay readable. You can force one, two, or four invoices per page and show cut guides. Export writes one PDF. OFD and XML files stay in the queue for the other tools, and are skipped by layout.
2. **Extract.** The plugin reads text from PDF, OFD, and XML invoices, including the national digital-invoice XML and older VAT XML. Scanned PDFs and pictures fall back to on-device text recognition. Review the invoice number, date, buyer, seller, tax IDs, and amounts before exporting CSV. Duplicate invoice numbers are marked in the list.
3. **Rename.** The default template is `{日期}_{销售方}_{价税合计}_{发票号码}`. Missing fields are left out. Copy into a folder you choose, or rename the files in place after confirmation. Names that collide gain a numeric suffix. The same template is in Settings.
4. **File into folders.** Group by issue month, seller, buyer, or invoice type. Copy is the default. Moving files asks for confirmation and removes them from the original location.

Drag files or folders onto the window, or paste files and PDF data from the clipboard. Folder import skips hidden items, packages, and symbolic links, and stops after 400 files. Files larger than 40 MB are skipped. One layout pass accepts at most 200 pages.
