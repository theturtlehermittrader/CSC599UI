The final working version of the Expert Advisor (EA) is tree599_v5_2.mq5.
The following are where each file needs to be placed for the EA to function within the MetaTrader 5  (MT5) client terminal.
tree599_v5_2.mq5 is placed in the Experts folder. From the MT5 install location then \MetaQuotes\Terminal\{MT5_install_identifier}\MQL5\Experts .
All .mqh files are header files required for tree599_v5_2.mq5 to run so they are placed in the Include folder \MetaQuotes\Terminal\{MT5_install_identifier}\MQL5\Include .
The custom built indicator tree599_MarketStructure_1_0.mq5 is to be placed in the Indicators folder \MetaQuotes\Terminal\{MT5_install_identifier}\MQL5\Indicators .
Both tree599_MarketStructure_1_0.mq5 and tree599_v5_2.mq5 need to be compiled once in their respective folders before the EA becomes available in the client terminal and can be attach to a chart.
