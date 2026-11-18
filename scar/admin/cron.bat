@echo off

REM ========================================
REM
REM run this every minute via Task Scheduler
REM kinda like a cron job on UNIX
REM
REM ========================================


c:\php\php.exe -f C:\inetpub\wwwroot\scar\index.php op=process_approved
