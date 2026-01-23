const express = require('express');
const bodyParser = require('body-parser');
const admin = require('firebase-admin');

// Service account path (update if needed)
// 🚨 IMPORTANT: DOUBLE-CHECK THIS PATH. IF THE FILE IS MISSING, FIREBASE INIT WILL CRASH.
const serviceAccountPath = 'C:/Users/nchim/Downloads/ussd-payments-firebase-adminsdk-fbsvc-88a95c87a2.json';

try {
    // Initialize Firebase Admin SDK
    admin.initializeApp({
        credential: admin.credential.cert(serviceAccountPath),
        databaseURL: 'https://ussd-payments-default-rtdb.firebaseio.com'
    });
} catch (e) {
    console.error('FIREBASE INITIALIZATION ERROR: Check your serviceAccountPath and ensure the file exists.', e);
}

const db = admin.database();
const app = express();

// Use body-parser middleware to process URL-encoded data (required by Africa's Talking)
app.use(bodyParser.urlencoded({ extended: false }));

// Helper function to check bus existence
const getBus = async (numberPlate) => {
    // Use toUpperCase() to ensure consistent key storage
    const snapshot = await db.ref('buses').child(numberPlate.toUpperCase()).once('value');
    return snapshot.val();
};

// Helper function to validate number plate
// Allows three letters followed by numbers, or alphanumeric with a minimum length
const isValidNumberPlate = (plate) => /^[A-Z0-9]+$/.test(plate) && plate.length >= 4;

// USSD endpoint
app.post('/ussd', async (req, res) => {
    
    // Set header immediately and use a full try/catch
    res.set('Content-Type', 'text/plain');
    
    if (!req.body) {
        console.error('Request body is undefined. Check body-parser setup or incoming request format.');
        return res.send('END Server Error: Could not read request data.');
    }

    const { sessionId, serviceCode, phoneNumber, text } = req.body;
    let response = '';

    console.log('Incoming USSD Request:', { sessionId, phoneNumber, text });

    const userInput = (text || '').split('*').filter(input => input !== '');

    try {
        if (text === '') {
            // Level 0: Main Menu
            response = `CON Welcome to Kulima Tower Levy System
1. Pay Levy
2. Check Payment History
3. Exit`;

        } else if (userInput[0] === '1') {
            // --- USSD FLOW 1: PAY LEVY (MODIFIED) ---
            if (userInput.length === 1) {
                response = `CON Pay Levy Options:
1. Pay for Registered Bus
2. Register New Bus`;
            }

            // Option 1: Pay for Registered Bus (1*1...)
            else if (userInput[1] === '1') {
                if (userInput.length === 2) {
                    response = `CON Enter Vehicle Number Plate (e.g., ABC1234):`;
                } 
                
                // STEP 1*1*PLATE (length 3): Check Plate and Confirm Details
                else if (userInput.length === 3) {
                    const numberPlate = userInput[2].toUpperCase();
                    if (!isValidNumberPlate(numberPlate)) {
                        response = `END Invalid number plate format. Please try again.`;
                    } else {
                        const busData = await getBus(numberPlate);
                        if (!busData) {
                            response = `END Bus ${numberPlate} is not registered. Please use option 2 to register.`;
                        } else {
                            // Display driver details (like the Flutter app) and ask for confirmation
                            response = `CON Bus Details Found:
Plate: ${numberPlate}
Driver: ${busData.driverName} ${busData.driverSurname}
Phone: ${busData.phoneNumber.trim()}
1. Proceed to Amount Entry
2. Cancel`;
                        }
                    }
                } 
                
                // STEP 1*1*PLATE*CONFIRMATION (length 4): Get Amount
                else if (userInput.length === 4) {
                    const confirmation = userInput[3];
                    if (confirmation === '2') {
                         response = `END Payment cancelled. Thank you.`;
                    } else if (confirmation === '1') {
                         response = `CON Enter Levy Amount (ZMW):`;
                    } else {
                         response = `END Invalid option selected. Please start over.`;
                    }
                }
                
                // STEP 1*1*PLATE*CONFIRMATION*AMOUNT (length 5): Get Provider
                else if (userInput.length === 5) {
                    const amount = parseFloat(userInput[4]);
                    if (isNaN(amount) || amount <= 0) {
                        response = `END Invalid amount entered. Please try again.`;
                    } else {
                        response = `CON Confirm Payment Details:
Bus: ${userInput[2].toUpperCase()}
Amount: ZMW ${amount.toFixed(2)}
Select Payment Method:
1. Airtel Money
2. MTN Mobile Money
3. Zamtel Mobile Money`;
                    }
                } 
                
                // STEP 1*1*PLATE*CONFIRMATION*AMOUNT*PROVIDER (length 6): Process Payment
                else if (userInput.length === 6) {
                    const [,, numberPlate, confirmation, amountStr, providerChoice] = userInput;
                    const numberPlateUpper = numberPlate.toUpperCase();
                    const amount = parseFloat(amountStr);
                    
                    let provider = 'Unknown';
                    if (providerChoice === '1') provider = 'Airtel Money';
                    else if (providerChoice === '2') provider = 'MTN Mobile Money';
                    else if (providerChoice === '3') provider = 'Zamtel Mobile Money';

                    if (provider === 'Unknown') {
                        response = `END Invalid payment option selected. Please try again.`;
                    } else {
                        
                        // 1. Prepare data (synchronous)
                        const transactionRef = db.ref('transactions').push();
                        
                        // We must await the bus data retrieval to get the driver names
                        const busData = await getBus(numberPlateUpper); 

                        const transactionData = {
                            sessionId,
                            phoneNumber,
                            numberPlate: numberPlateUpper,
                            amount: amount,
                            provider,
                            timestamp: Date.now(),
                            status: 'Completed',
                            driverName: busData ? busData.driverName : 'N/A',
                            driverSurname: busData ? busData.driverSurname : 'N/A',
                        };
                        
                        // 2. IMPORTANT FIX: Start the database write but DO NOT await it.
                        // This allows the server to send the response immediately.
                        transactionRef.set(transactionData)
                            .then(() => {
                                // Log success in the background
                                console.log(`Transaction ${transactionRef.key} recorded successfully (non-blocking).`);
                            })
                            .catch(error => {
                                // Log failure in the background
                                console.error(`Failed to record transaction ${transactionRef.key} (non-blocking):`, error);
                            });

                        // 3. Send the immediate END response to the user.
                        response = `END Payment of ZMW ${amount.toFixed(2)} for ${numberPlateUpper} via ${provider} has been initiated. Thank you!`;
                    }
                } else {
                    response = `END Invalid entry in payment flow.`;
                }
            }

            // Option 2: Register New Bus (1*2...) - UNCHANGED
            else if (userInput[1] === '2') {
                if (userInput.length === 2) {
                    response = `CON Enter Vehicle Number Plate to Register (e.g., ABC1234):`;
                } else if (userInput.length === 3) {
                    const numberPlate = userInput[2].toUpperCase();
                    if (!isValidNumberPlate(numberPlate)) {
                        response = `END Invalid number plate format. Please try again.`;
                    } else {
                        const busData = await getBus(numberPlate);
                        if (busData) {
                            response = `END Bus ${numberPlate} is already registered. Please use the 'Pay' option.`;
                        } else {
                            response = `CON Enter Driver Name:`;
                        }
                    }
                } else if (userInput.length === 4) {
                    response = `CON Enter Driver Surname:`;
                } else if (userInput.length === 5) {
                    const [, , numberPlate, driverName, driverSurname] = userInput;
                    const numberPlateUpper = numberPlate.toUpperCase();
                    if (driverName.length < 2 || driverSurname.length < 2) {
                        response = `END Invalid name or surname. Must be at least 2 characters. Try again.`;
                    } else {
                        await db.ref('buses').child(numberPlateUpper).set({
                            driverName: driverName.trim(),
                            driverSurname: driverSurname.trim(),
                            phoneNumber: phoneNumber.trim(),
                            timestamp: Date.now(),
                            registeredBy: phoneNumber.trim(),
                        });
                        response = `END Registration successful! Bus ${numberPlateUpper} is now registered.`;
                    }
                } else {
                    response = `END Invalid entry in registration flow.`;
                }
            } else {
                 response = `END Invalid option selected in Pay Levy menu.`;
            }
        }

        // --- USSD FLOW 2: CHECK PAYMENT HISTORY (NO CHANGES NEEDED HERE) ---
        else if (userInput[0] === '2') {
            if (userInput.length === 1) {
                // 2: Ask for the number plate
                response = `CON Enter the Vehicle Number Plate to check history:`;
            } else if (userInput.length === 2) {
                // 2*PLATE: Fetch history for the plate
                const numberPlate = userInput[1].toUpperCase();

                if (!isValidNumberPlate(numberPlate)) {
                    response = `END Invalid number plate format. Please try again.`;
                } else {
                    // Query Firebase for transactions matching the numberPlate field (more reliable than 'busId')
                    const transactionsRef = db.ref('transactions').orderByChild('numberPlate').equalTo(numberPlate);
                    const snapshot = await transactionsRef.once('value');
                    const transactions = snapshot.val();

                    if (transactions) {
                        // Get last 5 transactions, format, and display
                        const history = Object.values(transactions)
                            .sort((a, b) => b.timestamp - a.timestamp)
                            .slice(0, 5)
                            .map(t => `${new Date(t.timestamp).toLocaleDateString()}: ZMW ${parseFloat(t.amount).toFixed(2)} (${t.provider})`)
                            .join('\n');

                        response = `END History for ${numberPlate} (Last 5):\n${history}`;
                    } else {
                        response = `END No payment history found for bus ${numberPlate}.`;
                    }
                }
            } else {
                response = `END Invalid entry in history lookup flow.`;
            }
        }

        // --- Option 3: Exit (3) ---
        else if (userInput[0] === '3') {
            response = `END Thank you for using Kulima Tower Levy System.`;
        }

        // --- Invalid Main Menu Option ---
        else {
            response = `END Invalid option. Please try again.`;
        }

    } catch (error) {
        // Log error and send a generic message to the user
        console.error('USSD Logic ERROR (Caught):', error);
        response = `END An unexpected error occurred on the server. Please try again later.`;
    }

    // Send the final response
    res.send(response);
});

// Start server
const PORT = process.env.PORT || 3000;
app.listen(PORT, () => {
    console.log(`Server running on port ${PORT}`);
});