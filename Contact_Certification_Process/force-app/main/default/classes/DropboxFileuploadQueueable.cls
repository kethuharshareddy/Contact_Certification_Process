public class DropboxFileuploadQueueable implements Queueable, Database.Allowscallouts {
    
    public Map<String, Blob> PdfObjects;
    public Map<Id, Contact> ContactRecords;
    public String FolderPath = '/certificates/';
    
    public DropboxFileuploadQueueable(Map<String, Blob> pdfObject, Map<Id, Contact> contactRecords) {
        this.PdfObjects = pdfObject;
        this.ContactRecords = contactRecords; 
    }
    
    public class UploadSessions {
        public String sessionId;
        public String contactName;
        public Blob pdfData;
        public String AccountFolderPath;
    }
    
    public void execute(QueueableContext context) {
        try {
            // Step 1: Process folders and get mapping
            Map<String, String> contactToFolderMap = processFolders(this.ContactRecords);
            
            // Step 2: Creating session ids with folder paths
            List<UploadSessions> allSessions = createSessions(contactToFolderMap);
            
            if(allSessions.isEmpty()) return;
            
            // SIMPLE HEAP CHECK: Show starting memory
            System.debug('START Heap: ' + Limits.getHeapSize() + '/Total heap limit:' + Limits.getLimitHeapSize() + ' bytes');
            
            // Check if any file is too large (>6MB)
            Integer BATCH_SIZE = 2;
            for(UploadSessions session : allSessions) {
                if(session.pdfData != null && session.pdfData.size() > 6000000) {
                    System.debug('Large file detected: ' + session.contactName + ' (' + session.pdfData.size() + ' bytes)');
                    BATCH_SIZE = 1;
                    break;
                }
            }
            System.debug('Using batch size: ' + BATCH_SIZE);
            
            List<UploadSessions> successfulSessions = new List<UploadSessions>();
            
            for(Integer i = 0; i < allSessions.size(); i += BATCH_SIZE) {
                // Show heap before each batch
                System.debug('Batch ' + i + ' - Heap before: ' + Limits.getHeapSize() + ' bytes');
                
                // Create a small batch
                List<UploadSessions> smallBatch = new List<UploadSessions>();
                for(Integer j = i; j < Math.min(i + BATCH_SIZE, allSessions.size()); j++) {
                    smallBatch.add(allSessions[j]);
                }
                
                try {
                    // Step 3: Fill sessions with PDFs (ONE HTTP call for this batch)
                    fillSessionsWithPDFs(smallBatch);
                    
                    // Add to successful list
                    successfulSessions.addAll(smallBatch);
                    
                    // Show heap after each batch
                    System.debug('Batch ' + i + ' - Heap after: ' + Limits.getHeapSize() + ' bytes');
                    
                    // Clear variables to free heap
                    smallBatch.clear();
                } catch(Exception e) {
                    ErrorHandler.logError('DropboxFileuploadQueueable', 'execute - fillSessions loop', 
                                          'Batch index: ' + i, null, e);
                    System.debug('Error processing batch ' + i + ': ' + e.getMessage());
                }
            }
            
            if(!successfulSessions.isEmpty()) {
                // Step 4: Upload the PDFs (commit sessions)
                Map<String, String> fileIds = commitAndGetFileIds(successfulSessions); 
                
                if(!fileIds.isEmpty()) {
                    // Step 5: Update contacts
                    updateContacts(fileIds);
                }
            }
            
            // FINAL HEAP CHECK
            System.debug('END - Heap: ' + Limits.getHeapSize() + '/' + Limits.getLimitHeapSize() + ' bytes');
            
        } catch(Exception e) {
            ErrorHandler.logError('DropboxFileuploadQueueable', 'execute', 
                                  'PdfObjects size: ' + (PdfObjects != null ? PdfObjects.size() : 0), 
                                  null, e);
        }
    }
    
    
    public Map<String, String> processFolders(Map<Id, Contact> contactsMap) {
        Map<String, String> contactToFolderMap = new Map<String, String>();
        
        try {
            // Step 1: Get list of existing folders
            Set<String> existingFolders = getExistingFolders();
            
            // Step 2: Group contacts by account
            Map<String, Set<String>> accountToContacts = new Map<String, Set<String>>();
            Set<String> foldersToCreate = new Set<String>();
            
            for(Contact con : contactsMap.values()) {
                if(con.AccountId == null) {
                    continue;
                }
                
                // Create unique contact key
                String contactKey = con.Name + '_' + con.Id;
                
                String accountFolderPath = FolderPath + con.Account.Name;
                
                // Group contacts by account
                if(!accountToContacts.containsKey(con.Account.Name)) {
                    accountToContacts.put(con.Account.Name, new Set<String>());
                }
                accountToContacts.get(con.Account.Name).add(contactKey);
                
                // Store mapping
                contactToFolderMap.put(contactKey, accountFolderPath);
                
                // Check if folder needs to be created
                if(!existingFolders.contains(accountFolderPath)) {
                    foldersToCreate.add(accountFolderPath);
                }
            }
            
            // Step 3: Create missing folders if any
            if(!foldersToCreate.isEmpty()) {
                createFolders(new List<String>(foldersToCreate));
            }
            
        } catch(Exception e) {
            System.debug('Error in processFolders: ' + e.getMessage());
            ErrorHandler.logError('DropboxFileuploadQueueable', 'processFolders', 
                                 'Contacts count: ' + contactsMap.size(), null, e);
        }
        
        return contactToFolderMap;
    }
    
    private Set<String> getExistingFolders() {
        Set<String> existingFolders = new Set<String>();
        
        try {
            HttpRequest req = new HttpRequest();
            req.setEndpoint('callout:Dropbox_API/files/list_folder');
            req.setMethod('POST');
            req.setHeader('Content-Type', 'application/json');
            req.setBody(JSON.serialize(new Map<String, Object>{
                'path' => FolderPath,
                'recursive' => false
            }));
            
            HttpResponse res = new Http().send(req);
            
            if(res.getStatusCode() == 200) {
                Map<String, Object> response = (Map<String, Object>)JSON.deserializeUntyped(res.getBody());
                List<Object> entries = (List<Object>)response.get('entries');
                
                for(Object entryObj : entries) {
                    Map<String, Object> entry = (Map<String, Object>)entryObj;
                    if(entry.get('.tag') == 'folder') {
                        existingFolders.add((String)entry.get('path_display'));
                    }
                }
            }
        } catch(Exception e) {
            System.debug('Error in getExistingFolders: ' + e.getMessage());
        }
        
        return existingFolders;
    }
    
    private void createFolders(List<String> folderPaths) {
        for(String path : folderPaths) {
            try {
                HttpRequest req = new HttpRequest();
                req.setEndpoint('callout:Dropbox_API/files/create_folder_v2');
                req.setMethod('POST');
                req.setHeader('Content-Type', 'application/json');
                req.setBody(JSON.serialize(new Map<String, Object>{
                    'path' => path,
                    'autorename' => false
                }));
                
                HttpResponse res = new Http().send(req);
                
                if(res.getStatusCode() == 200) {
                    System.debug('Created folder: ' + path);
                } else {
                    System.debug('Failed to create folder ' + path + ': ' + res.getBody());
                }
            } catch(Exception e) {
                System.debug('Error creating folder ' + path + ': ' + e.getMessage());
            }
        }
    }
    
    public List<UploadSessions> createSessions(Map<String, String> contactToFolderMap) {
        List<UploadSessions> sessions = new List<UploadSessions>();
        
        System.debug('Creating ' + PdfObjects.keySet().size() + ' empty sessions.');
        
        HttpRequest req = new HttpRequest();
        req.setEndpoint('callout:Dropbox_API/files/upload_session/start_batch');
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/json');
        
        req.setBody(JSON.serialize(new Map<String, Object>{
            'num_sessions' => PdfObjects.keySet().size(),
            'session_type' => new Map<String, Object>{ '.tag' => 'concurrent' }
        }));
        
        HttpResponse response = new Http().send(req);
        System.debug('Create sessions response: ' + response.getStatusCode());
        
        if(response.getStatusCode() != 200) {
            ErrorHandler.logError('DropboxFileuploadQueueable', 'createSessions', 
                                 req.getBody(), response.getBody(), null);
            throw new CalloutException('Failed to create sessions: ' + response.getStatusCode());
        }
        
        Map<String, Object> responseBody = (Map<String, Object>)JSON.deserializeUntyped(response.getBody());
        List<String> sessionIdsList = new List<String>();
        
        if(responseBody.get('session_ids') != null) {
            for(Object obj : (List<Object>)responseBody.get('session_ids')) {
                sessionIdsList.add((String)obj);
            }
        }
        
        Integer i = 0;
        for(String conName : PdfObjects.keySet()) {
            UploadSessions session = new UploadSessions();
            
            if(i < sessionIdsList.size()) {
                session.sessionId = sessionIdsList[i++];
            } else {
                continue;
            }
            
            session.contactName = conName;
            session.pdfData = PdfObjects.get(conName);
            
            // Extract contact ID and get folder path
            try {
                String fileNameWithoutExt = conName.replace('.pdf', '');
                String contactIdStr = fileNameWithoutExt.substringAfterLast('_');
                Id contactId = Id.valueOf(contactIdStr);
                
                String contactKey = ContactRecords.get(contactId).Name + '_' + contactId;
                session.AccountFolderPath = contactToFolderMap.get(contactKey);
                
                // DEBUG: Log folder path
                System.debug('Contact: ' + contactKey + ' -> Folder: ' + session.AccountFolderPath);
                
                if(session.AccountFolderPath == null) {
                    session.AccountFolderPath = FolderPath;
                }
            } catch(Exception e) {
                session.AccountFolderPath = FolderPath;
                System.debug('Error getting folder path: ' + e.getMessage());
            }
            
            sessions.add(session);
        }
        return sessions;
    }
    
    public void fillSessionsWithPDFs(List<UploadSessions> sessions) {
        try {
            if(sessions.isEmpty()) return;
            
            System.debug('fillSessions START - Heap: ' + Limits.getHeapSize() + ' bytes');
            
            List<Map<String, Object>> entries = new List<Map<String, Object>>();
            String combinedBase64 = '';
            
            for(UploadSessions session : sessions) {
                if(session.pdfData == null) continue;
                
                entries.add(new Map<String, Object>{
                    'close' => true,
                    'cursor' => new Map<String, Object>{
                        'offset' => 0,
                        'session_id' => session.sessionId
                    },
                    'length' => session.pdfData.size()
                });
                
                combinedBase64 += EncodingUtil.base64Encode(session.pdfData);
            }
            
            if(entries.isEmpty()) return;
            
            HttpRequest req = new HttpRequest();
            req.setEndpoint('callout:Dropbox_Content/files/upload_session/append_batch');
            req.setMethod('POST');
            req.setHeader('Content-Type', 'application/octet-stream');
            
            String apiArgs = JSON.serialize(new Map<String, Object>{'entries' => entries});
            req.setHeader('Dropbox-API-Arg', apiArgs);
            
            Blob requestBody = EncodingUtil.base64Decode(combinedBase64);
            req.setBodyAsBlob(requestBody);
            
            HttpResponse res = new Http().send(req);
            
            if(res.getStatusCode() != 200) {
                ErrorHandler.logError('DropboxFileuploadQueueable', 'fillSessionsWithPDFs', 
                                      apiArgs, res.getBody(), null);
                System.debug('Error response: ' + res.getBody());
            }
            
            System.debug('Batch response: ' + res.getStatusCode());
            
        } catch(Exception e) {
            ErrorHandler.logError('DropboxFileuploadQueueable', 'fillSessionsWithPDFs', 
                                  null, null, e);
            throw e;
        }
    }
    
    // FIXED VERSION: Step 3: move all boxes to final location
    private Map<String, String> commitAndGetFileIds(List<UploadSessions> sessions) { 
        try {
            System.debug('STEP 3: Committing sessions and getting file IDs');
            List<Map<String, Object>> moveInstructions = new List<Map<String, Object>>();
            
            // DEBUG: Print session data
            System.debug('=== DEBUG: Session Data ===');
            for(UploadSessions session : sessions) {
                System.debug('Session: ' + session.contactName);
                System.debug('  - AccountFolderPath: ' + session.AccountFolderPath);
                System.debug('  - Has PDF Data: ' + (session.pdfData != null));
            }
            
            for(UploadSessions session : sessions) {
                if(session.pdfData == null) continue;
                
                // CRITICAL FIX: Properly construct the full file path
                String basePath = session.AccountFolderPath;
                if(basePath == null || basePath == '') {
                    basePath = FolderPath;
                }
                
                // Ensure basePath has exactly one trailing slash
                basePath = basePath.removeEnd('/') + '/';
                
                String fileName = session.contactName;
                String fullPath = basePath + fileName;
                
                // DEBUG: Log the constructed path
                System.debug('Path Construction for ' + fileName + ':');
                System.debug('  - Base Path: ' + basePath);
                System.debug('  - Full Path: ' + fullPath);
                
                moveInstructions.add(new Map<String, Object>{
                    'cursor' => new Map<String, Object>{
                        'session_id' => session.sessionId,
                        'offset' => session.pdfData.size()
                    },
                    'commit' => new Map<String, Object>{
                        'path' => fullPath,
                        'mode' => 'add',
                        'autorename' => true,  // Allow auto-renaming if file exists
                        'mute' => false,       
                        'strict_conflict' => false
                    }
                });
            }
            
            if(moveInstructions.isEmpty()) {
                System.debug('No valid sessions to commit');
                return new Map<String, String>();
            }
            
            // Single call to move ALL boxes
            HttpRequest req = new HttpRequest();
            req.setEndpoint('callout:Dropbox_API/files/upload_session/finish_batch_v2');
            req.setMethod('POST');
            req.setHeader('Content-Type', 'application/json');
            
            String requestBody = JSON.serialize(new Map<String, Object>{'entries' => moveInstructions});
            req.setBody(requestBody);
            
            System.debug('Sending commit request with ' + moveInstructions.size() + ' entries');
            
            HttpResponse res = new Http().send(req);
            
            if(res.getStatusCode() != 200) {
                ErrorHandler.logError('DropboxFileuploadQueueable', 'commitAndGetFileIds', 
                                    requestBody, res.getBody(), null);
                System.debug('ERROR from Dropbox: ' + res.getStatusCode() + ' - ' + res.getBody());
            } else {
                System.debug('SUCCESS from Dropbox: ' + res.getStatusCode() + ' - ' + res.getBody());
            }
            
            Map<String, String> fileIds = new Map<String, String>(); 
            
            if(res.getStatusCode() == 200) {
                Map<String, Object> response = (Map<String, Object>)JSON.deserializeUntyped(res.getBody());
                List<Object> results = (List<Object>)response.get('entries');
                
                for(Integer i = 0; i < results.size(); i++) {
                    Map<String, Object> result = (Map<String, Object>)results[i];
                    String tag = String.valueOf(result.get('.tag'));
                    
                    if(tag == 'success') {
                        String dropboxFileId = String.valueOf(result.get('id'));
                        String fileName = String.valueOf(result.get('name'));
                        fileIds.put(fileName, dropboxFileId);
                        System.debug('Successfully saved: ' + fileName + ' with ID: ' + dropboxFileId);
                    } else if(tag == 'failure') {
                        String errorDetails = JSON.serialize(result);
                        ErrorHandler.logError('DropboxFileuploadQueueable', 'commitAndGetFileIds - failure', 
                                            'Session: ' + sessions[i].sessionId, errorDetails, null);
                        System.debug('Failed to save file: ' + errorDetails);
                    }
                }
            }
            
            return fileIds;
        } catch(Exception e) {
            ErrorHandler.logError('DropboxFileuploadQueueable', 'commitAndGetFileIds', 
                                null, null, e);
            return new Map<String, String>();
        }
    }
    
    private void updateContacts(Map<String, String> fileIds) {
        try {
            System.debug('STEP 4: Updating ' + fileIds.size() + ' contacts.');
            
            if(fileIds.isEmpty()) return;
            
            List<Messaging.SingleEmailMessage> emails = new List<Messaging.SingleEmailMessage>();        
            List<Contact> toUpdate = new List<Contact>();
            
            for(String fileName : fileIds.keySet()) { 
                try {
                    Id contactId = Id.valueOf(fileName.removeEnd('.pdf').substringAfterLast('_'));
                    
                    toUpdate.add(new Contact(
                        Id = contactId,
                        DropBox_Id__c = fileIds.get(fileName), 
                        Status__c = 'Active'
                    ));
                    
                    Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
                    mail.setToAddresses(new String[]{ContactRecords.get(contactId).email});
                    mail.setSubject('Your Certificate is Ready');
                    
                    String documentUrl = 'https://www.dropbox.com/home/certificates?preview=' + 
                                         EncodingUtil.urlEncode(fileName, 'UTF-8');
                    
                    String emailBody = 'Hello ' + ContactRecords.get(contactId).Name + ',\n\n';
                    emailBody += 'Your certificate is ready.\n';
                    emailBody += 'Open it here:' + documentUrl + '\n\n';
                    mail.setPlainTextBody(emailBody);
                    emails.add(mail);
                } catch(Exception contactError) {
                    ErrorHandler.logError('DropboxFileuploadQueueable', 'updateContacts - loop', 
                                        'FileName: ' + fileName, null, contactError);
                }
            }
            
            if(!toUpdate.isEmpty()) {
                update toUpdate;
                System.debug('Successfully updated ' + toUpdate.size() + ' contacts');
            }
            
            if(!emails.isEmpty()) {
                try {
                    Messaging.sendEmail(emails);
                    System.debug('Sent ' + emails.size() + ' emails');
                } catch(Exception emailError) {
                    ErrorHandler.logError('DropboxFileuploadQueueable', 'updateContacts - sendEmail', 
                                        'Email count: ' + emails.size(), null, emailError);
                }
            }
        } catch(Exception e) {
            ErrorHandler.logError('DropboxFileuploadQueueable', 'updateContacts', 
                                'FileIds count: ' + fileIds.size(), null, e);
        }
    }
}